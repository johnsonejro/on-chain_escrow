;; title: chain_escrow
;; version: 1.0.0
;; summary: On-Chain Escrow System with multi-party, milestone, and arbitrator support
;; description: Secure escrow contract allowing buyers/sellers to transact with optional arbitrator dispute resolution

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_ESCROW_NOT_FOUND (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_INVALID_STATUS (err u103))
(define-constant ERR_ALREADY_RESOLVED (err u104))
(define-constant ERR_NOT_ARBITRATOR (err u105))
(define-constant ERR_MILESTONE_NOT_FOUND (err u106))
(define-constant ERR_INSUFFICIENT_FUNDS (err u107))
(define-constant ERR_ARBITRATOR_NOT_REGISTERED (err u108))

;; data vars
;; Protocol fee percentage (0-1000 basis points = 0-10%)
(define-data-var protocol-fee-bps uint u25) ;; 0.25%
(define-data-var collected-fees uint u0)
(define-data-var escrow-nonce uint u0)

;; data maps
;; Escrow state: Pending=0, Delivered=1, Disputed=2, Resolved=3, Refunded=4, Completed=5
(define-map escrows
  uint
  {
    buyer: principal,
    seller: principal,
    arbitrator: (optional principal),
    amount: uint,
    status: uint,
    created-at: uint,
    milestones: (list
      10
      {
        milestone-id: uint,
        amount: uint,
        status: uint,
        description: (string-ascii 100),
      }
    ),
  }
)

;; Track individual milestone states
(define-map milestone-states
  {
    escrow-id: uint,
    milestone-id: uint,
  }
  {
    released: bool,
    disputed: bool,
    resolved-in-favor: (optional principal),
  }
)

;; Arbitrator registration and reputation tracking
(define-map arbitrators
  principal
  {
    registered: bool,
    total-cases: uint,
    successful-resolutions: uint,
    reputation-score: uint,
  }
)

;; Multi-party escrow support: track participants and their stakes
(define-map escrow-participants
  {
    escrow-id: uint,
    participant: principal,
  }
  {
    role: (string-ascii 10), ;; "buyer" or "seller"
    stake-amount: uint,
    confirmed: bool,
  }
)

;; private functions

;; Get milestone amount helper
(define-private (get-milestone-amount (milestone {
  milestone-id: uint,
  amount: uint,
  status: uint,
  description: (string-ascii 100),
}))
  (get amount milestone)
)

;; Get milestone ID helper  
(define-private (get-milestone-id (milestone {
  milestone-id: uint,
  amount: uint,
  status: uint,
  description: (string-ascii 100),
}))
  (get milestone-id milestone)
)

;; Check if milestone exists in escrow
(define-private (milestone-exists?
    (escrow-id uint)
    (milestone-id uint)
    (milestones (list 10
      {
      milestone-id: uint,
      amount: uint,
      status: uint,
      description: (string-ascii 100),
    }))
  )
  (is-some (index-of (map get-milestone-id milestones) milestone-id))
)

;; Find milestone in list - simplified approach using element-at with index
(define-private (find-milestone
    (target-id uint)
    (milestones (list 10
      {
      milestone-id: uint,
      amount: uint,
      status: uint,
      description: (string-ascii 100),
    }))
  )
  (let ((milestone-ids (map get-milestone-id milestones)))
    (match (index-of milestone-ids target-id)
      some-index (element-at milestones some-index)
      none
    )
  )
)

;; Initialize milestone state
(define-private (init-milestone-state (data {
  escrow-id: uint,
  milestone: {
    milestone-id: uint,
    amount: uint,
    status: uint,
    description: (string-ascii 100),
  },
}))
  (map-set milestone-states {
    escrow-id: (get escrow-id data),
    milestone-id: (get milestone-id (get milestone data)),
  } {
    released: false,
    disputed: false,
    resolved-in-favor: none,
  })
)

;; Release milestone funds to seller
(define-private (release-milestone-funds
    (escrow-id uint)
    (milestone-id uint)
  )
  (let (
      (escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
      (milestone (unwrap! (find-milestone milestone-id (get milestones escrow))
        ERR_MILESTONE_NOT_FOUND
      ))
    )
    (let (
        (protocol-fee (/ (* (get amount milestone) (var-get protocol-fee-bps)) u10000))
        (seller-amount (- (get amount milestone) protocol-fee))
      )
      (try! (as-contract (stx-transfer? seller-amount tx-sender (get seller escrow))))
      (var-set collected-fees (+ (var-get collected-fees) protocol-fee))
      (print {
        event: "MilestoneFundsReleased",
        escrow-id: escrow-id,
        milestone-id: milestone-id,
        amount: seller-amount,
      })
      (ok true)
    )
  )
)

;; Refund milestone funds to buyer
(define-private (refund-milestone-funds
    (escrow-id uint)
    (milestone-id uint)
  )
  (let (
      (escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
      (milestone (unwrap! (find-milestone milestone-id (get milestones escrow))
        ERR_MILESTONE_NOT_FOUND
      ))
    )
    (try! (as-contract (stx-transfer? (get amount milestone) tx-sender (get buyer escrow))))
    (print {
      event: "MilestoneRefunded",
      escrow-id: escrow-id,
      milestone-id: milestone-id,
      amount: (get amount milestone),
    })
    (ok true)
  )
)

;; Update arbitrator reputation
(define-private (update-arbitrator-reputation
    (arbitrator principal)
    (successful bool)
  )
  (let ((current-info (unwrap! (map-get? arbitrators arbitrator) ERR_NOT_ARBITRATOR)))
    (let (
        (new-total (+ (get total-cases current-info) u1))
        (new-successful (if successful
          (+ (get successful-resolutions current-info) u1)
          (get successful-resolutions current-info)
        ))
      )
      (let ((new-score (/ (* new-successful u100) new-total)))
        (map-set arbitrators arbitrator
          (merge current-info {
            total-cases: new-total,
            successful-resolutions: new-successful,
            reputation-score: new-score,
          })
        )
        (print {
          event: "ArbitratorReputationUpdated",
          arbitrator: arbitrator,
          new-score: new-score,
        })
        (ok true)
      )
    )
  )
)

;; Validate milestone list structure
(define-private (validate-milestones (milestones (list 10
  {
  milestone-id: uint,
  amount: uint,
  status: uint,
  description: (string-ascii 100),
})))
  (if (is-eq (len milestones) u0)
    true
    (fold validate-milestone-item milestones true)
  )
)

;; Validate individual milestone
(define-private (validate-milestone-item
    (milestone {
      milestone-id: uint,
      amount: uint,
      status: uint,
      description: (string-ascii 100),
    })
    (acc bool)
  )
  (and
    acc
    (> (get amount milestone) u0)
    (is-eq (get status milestone) u0) ;; Should be pending initially
    (> (len (get description milestone)) u0)
  )
)
