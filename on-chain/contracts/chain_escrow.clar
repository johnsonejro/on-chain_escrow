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
    (milestones (list
      10
      {
        milestone-id: uint,
        amount: uint,
        status: uint,
        description: (string-ascii 100),
      }
    ))
  )
  (is-some (index-of (map get-milestone-id milestones) milestone-id))
)

;; Find milestone in list - simplified approach using element-at with index
(define-private (find-milestone
    (target-id uint)
    (milestones (list
      10
      {
        milestone-id: uint,
        amount: uint,
        status: uint,
        description: (string-ascii 100),
      }
    ))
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
(define-private (validate-milestones (milestones (list
  10
  {
    milestone-id: uint,
    amount: uint,
    status: uint,
    description: (string-ascii 100),
  }
)))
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

;; public functions

;; Create new escrow (simplified without milestones for now)
(define-public (create-escrow
    (seller principal)
    (amount uint)
    (arbitrator (optional principal))
    (milestones (list 10
      {
      milestone-id: uint,
      amount: uint,
      status: uint,
      description: (string-ascii 100),
    }))
  )
  (let ((escrow-id (+ (var-get escrow-nonce) u1)))
    ;; Validate inputs
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= (stx-get-balance tx-sender) amount) ERR_INSUFFICIENT_FUNDS)
    (asserts! (not (is-eq seller tx-sender)) ERR_INVALID_AMOUNT)
    ;; Buyer cannot be seller
    (asserts!
      (or
        (is-none arbitrator)
        (default-to false
          (get registered (map-get? arbitrators (unwrap-panic arbitrator)))
        )
      )
      ERR_ARBITRATOR_NOT_REGISTERED
    )
    ;; Validate milestone structure if provided
    (asserts! (<= (len milestones) u10) ERR_INVALID_AMOUNT)
    ;; Max 10 milestones
    (asserts! (validate-milestones milestones) ERR_INVALID_AMOUNT)

    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))

    ;; Store escrow data
    (map-set escrows escrow-id {
      buyer: tx-sender,
      seller: seller,
      arbitrator: arbitrator,
      amount: amount,
      status: u0,
      created-at: stacks-block-height,
      milestones: milestones,
    })

    ;; Update nonce
    (var-set escrow-nonce escrow-id)

    ;; Emit event
    (print {
      event: "EscrowCreated",
      escrow-id: escrow-id,
      buyer: tx-sender,
      seller: seller,
      amount: amount,
    })
    (ok escrow-id)
  )
)

;; Confirm delivery (buyer confirms receipt)
(define-public (confirm-delivery
    (escrow-id uint)
    (milestone-id (optional uint))
  )
  (let ((escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
    (asserts! (is-eq tx-sender (get buyer escrow)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status escrow) u0) ERR_INVALID_STATUS)
    ;; Must be Pending

    (match milestone-id
      ;; Confirm specific milestone
      some-milestone
      (begin
        (asserts!
          (milestone-exists? escrow-id some-milestone (get milestones escrow))
          ERR_MILESTONE_NOT_FOUND
        )
        (map-set milestone-states {
          escrow-id: escrow-id,
          milestone-id: some-milestone,
        } {
          released: true,
          disputed: false,
          resolved-in-favor: (some (get seller escrow)),
        })
        (try! (release-milestone-funds escrow-id some-milestone))
        (print {
          event: "MilestoneConfirmed",
          escrow-id: escrow-id,
          milestone-id: some-milestone,
        })
      )
      ;; Confirm entire escrow
      (begin
        (map-set escrows escrow-id (merge escrow { status: u1 })) ;; Delivered
        (print {
          event: "DeliveryConfirmed",
          escrow-id: escrow-id,
          milestone-id: u0,
        })
      )
    )
    (ok true)
  )
)

;; Raise dispute
(define-public (raise-dispute
    (escrow-id uint)
    (milestone-id (optional uint))
  )
  (let ((escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
    (asserts!
      (or (is-eq tx-sender (get buyer escrow)) (is-eq tx-sender (get seller escrow)))
      ERR_UNAUTHORIZED
    )
    (asserts! (is-some (get arbitrator escrow)) ERR_NOT_ARBITRATOR)
    (asserts! (is-eq (get status escrow) u0) ERR_INVALID_STATUS)
    ;; Must be Pending

    (match milestone-id
      ;; Dispute specific milestone
      some-milestone
      (begin
        (asserts!
          (milestone-exists? escrow-id some-milestone (get milestones escrow))
          ERR_MILESTONE_NOT_FOUND
        )
        (map-set milestone-states {
          escrow-id: escrow-id,
          milestone-id: some-milestone,
        } {
          released: false,
          disputed: true,
          resolved-in-favor: none,
        })
        (print {
          event: "MilestoneDisputed",
          escrow-id: escrow-id,
          milestone-id: some-milestone,
        })
      )
      ;; Dispute entire escrow  
      (begin
        (map-set escrows escrow-id (merge escrow { status: u2 })) ;; Disputed
        (print {
          event: "DisputeRaised",
          escrow-id: escrow-id,
          milestone-id: u0,
        })
      )
    )
    (ok true)
  )
)

;; Resolve dispute (arbitrator only)
(define-public (resolve-dispute
    (escrow-id uint)
    (decision bool)
    (milestone-id (optional uint))
  )
  (let (
      (escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
      (arbitrator (unwrap! (get arbitrator escrow) ERR_NOT_ARBITRATOR))
    )
    (asserts! (is-eq tx-sender arbitrator) ERR_UNAUTHORIZED)

    (match milestone-id
      ;; Resolve specific milestone dispute
      some-milestone
      (begin
        (asserts!
          (milestone-exists? escrow-id some-milestone (get milestones escrow))
          ERR_MILESTONE_NOT_FOUND
        )
        (let ((winner (if decision
            (get seller escrow)
            (get buyer escrow)
          )))
          (map-set milestone-states {
            escrow-id: escrow-id,
            milestone-id: some-milestone,
          } {
            released: true,
            disputed: false,
            resolved-in-favor: (some winner),
          })
          (if decision
            (try! (release-milestone-funds escrow-id some-milestone))
            (try! (refund-milestone-funds escrow-id some-milestone))
          )
          (try! (update-arbitrator-reputation arbitrator true))
          (print {
            event: "MilestoneDisputeResolved",
            escrow-id: escrow-id,
            milestone-id: some-milestone,
            winner: winner,
          })
        )
      )
      ;; Resolve entire escrow dispute
      (begin
        (asserts! (is-eq (get status escrow) u2) ERR_INVALID_STATUS) ;; Must be Disputed
        (let ((winner (if decision
            (get seller escrow)
            (get buyer escrow)
          )))
          (if decision
            (begin
              (map-set escrows escrow-id (merge escrow { status: u3 })) ;; Resolved for seller
              (try! (withdraw-seller escrow-id))
            )
            (begin
              (map-set escrows escrow-id (merge escrow { status: u4 })) ;; Resolved for buyer
              (try! (refund-buyer escrow-id))
            )
          )
          (try! (update-arbitrator-reputation arbitrator true))
          (print {
            event: "MilestoneDisputeResolved",
            escrow-id: escrow-id,
            milestone-id: u0,
            winner: winner,
          })
        )
      )
    )
    (ok true)
  )
)

;; Refund buyer (admin or arbitrator in dispute)
(define-public (refund-buyer (escrow-id uint))
  (let ((escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
    (asserts!
      (or
        (is-eq tx-sender CONTRACT_OWNER)
        (is-eq tx-sender (unwrap! (get arbitrator escrow) ERR_NOT_ARBITRATOR))
      )
      ERR_UNAUTHORIZED
    )
    (asserts! (not (is-eq (get status escrow) u5)) ERR_ALREADY_RESOLVED)
    ;; Not Completed

    (let ((refund-amount (get amount escrow)))
      (try! (as-contract (stx-transfer? refund-amount tx-sender (get buyer escrow))))
      (map-set escrows escrow-id (merge escrow { status: u4 }))
      ;; Refunded
      (print {
        event: "RefundIssued",
        escrow-id: escrow-id,
        amount: refund-amount,
      })
      (ok true)
    )
  )
)

;; Withdraw funds to seller
(define-public (withdraw-seller (escrow-id uint))
  (let ((escrow (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
    (asserts!
      (or
        (is-eq (get status escrow) u1) ;; Delivered
        (is-eq (get status escrow) u3)
      )
      ERR_INVALID_STATUS
    )
    ;; Resolved for seller

    (let (
        (protocol-fee (/ (* (get amount escrow) (var-get protocol-fee-bps)) u10000))
        (seller-amount (- (get amount escrow) protocol-fee))
      )
      (try! (as-contract (stx-transfer? seller-amount tx-sender (get seller escrow))))
      (var-set collected-fees (+ (var-get collected-fees) protocol-fee))
      (map-set escrows escrow-id (merge escrow { status: u5 }))
      ;; Completed
      (print {
        event: "FundsReleased",
        escrow-id: escrow-id,
        seller: (get seller escrow),
        amount: seller-amount,
      })
      (ok true)
    )
  )
)

;; Register arbitrator (admin only)
(define-public (register-arbitrator (arbitrator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    ;; Validate arbitrator principal is not contract owner or already registered
    (asserts! (not (is-eq arbitrator CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    (asserts!
      (not (default-to false (get registered (map-get? arbitrators arbitrator))))
      ERR_UNAUTHORIZED
    )
    (map-set arbitrators arbitrator {
      registered: true,
      total-cases: u0,
      successful-resolutions: u0,
      reputation-score: u100, ;; Start with base score
    })
    (print {
      event: "ArbitratorRegistered",
      arbitrator: arbitrator,
    })
    (ok true)
  )
)

;; Update protocol fee (admin only)
(define-public (set-protocol-fee (new-fee-bps uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee-bps u1000) ERR_INVALID_AMOUNT) ;; Max 10%
    (var-set protocol-fee-bps new-fee-bps)
    (ok true)
  )
)

;; Withdraw protocol fees (admin only)
(define-public (withdraw-protocol-fees)
  (let ((fee-amount (var-get collected-fees)))
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> fee-amount u0) ERR_INSUFFICIENT_FUNDS)
    (try! (as-contract (stx-transfer? fee-amount tx-sender CONTRACT_OWNER)))
    (var-set collected-fees u0)
    (ok fee-amount)
  )
)

;; read only functions

;; Get escrow details
(define-read-only (get-escrow (escrow-id uint))
  (map-get? escrows escrow-id)
)

;; Get milestone state
(define-read-only (get-milestone-state
    (escrow-id uint)
    (milestone-id uint)
  )
  (map-get? milestone-states {
    escrow-id: escrow-id,
    milestone-id: milestone-id,
  })
)

;; Get arbitrator info
(define-read-only (get-arbitrator-info (arbitrator principal))
  (map-get? arbitrators arbitrator)
)

;; Get protocol fee
(define-read-only (get-protocol-fee)
  (var-get protocol-fee-bps)
)

;; Get collected fees
(define-read-only (get-collected-fees)
  (var-get collected-fees)
)

;; Check if arbitrator is registered
(define-read-only (is-registered-arbitrator (arbitrator principal))
  (default-to false (get registered (map-get? arbitrators arbitrator)))
)
