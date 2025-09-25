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
    milestones: (list 10
      {
      milestone-id: uint,
      amount: uint,
      status: uint,
      description: (string-ascii 100),
    }),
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
