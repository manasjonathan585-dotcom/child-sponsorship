;; Child Sponsorship Programs Smart Contract
;; Manages transparent fund allocation and education milestone tracking for sponsored children

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-milestone-exists (err u107))
(define-constant err-not-active (err u108))

;; Education levels
(define-constant education-level-primary u1)
(define-constant education-level-secondary u2)
(define-constant education-level-tertiary u3)

;; Milestone types
(define-constant milestone-enrollment u1)
(define-constant milestone-grade-completion u2)
(define-constant milestone-annual-progress u3)
(define-constant milestone-graduation u4)

;; Child status
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-graduated u3)

;; Data Variables
(define-data-var next-child-id uint u1)
(define-data-var next-sponsorship-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var total-funds-deposited uint u0)
(define-data-var total-funds-released uint u0)

;; Data Maps

;; Sponsor information
(define-map sponsors
  principal
  {
    registered-at: uint,
    total-contributed: uint,
    active-sponsorships: uint,
    is-active: bool
  }
)

;; Child information
(define-map children
  uint
  {
    name: (string-ascii 50),
    age: uint,
    education-level: uint,
    current-grade: uint,
    total-funds-received: uint,
    available-balance: uint,
    status: uint,
    registered-at: uint,
    guardian-contact: (string-ascii 100)
  }
)

;; Sponsorship relationships
(define-map sponsorships
  uint
  {
    sponsor: principal,
    child-id: uint,
    amount-pledged: uint,
    amount-released: uint,
    start-block: uint,
    is-active: bool
  }
)

;; Child funding balances
(define-map child-balances
  uint
  uint
)

;; Education milestones
(define-map milestones
  uint
  {
    child-id: uint,
    milestone-type: uint,
    description: (string-ascii 200),
    amount: uint,
    verified: bool,
    verified-by: (optional principal),
    verified-at: (optional uint),
    created-at: uint
  }
)

;; Mapping sponsor to child sponsorships
(define-map sponsor-child-map
  { sponsor: principal, child-id: uint }
  uint
)

;; Track milestones per child
(define-map child-milestone-count
  uint
  uint
)

;; Read-only functions

(define-read-only (get-sponsor-info (sponsor principal))
  (map-get? sponsors sponsor)
)

(define-read-only (get-child-info (child-id uint))
  (map-get? children child-id)
)

(define-read-only (get-sponsorship-info (sponsorship-id uint))
  (map-get? sponsorships sponsorship-id)
)

(define-read-only (get-milestone-info (milestone-id uint))
  (map-get? milestones milestone-id)
)

(define-read-only (get-child-balance (child-id uint))
  (default-to u0 (map-get? child-balances child-id))
)

(define-read-only (get-contract-stats)
  {
    total-children: (- (var-get next-child-id) u1),
    total-sponsorships: (- (var-get next-sponsorship-id) u1),
    total-milestones: (- (var-get next-milestone-id) u1),
    total-deposited: (var-get total-funds-deposited),
    total-released: (var-get total-funds-released)
  }
)

(define-read-only (get-sponsor-child-sponsorship (sponsor principal) (child-id uint))
  (map-get? sponsor-child-map { sponsor: sponsor, child-id: child-id })
)

(define-read-only (get-child-milestone-count (child-id uint))
  (default-to u0 (map-get? child-milestone-count child-id))
)

;; Private functions

(define-private (increment-child-id)
  (let ((current-id (var-get next-child-id)))
    (var-set next-child-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-sponsorship-id)
  (let ((current-id (var-get next-sponsorship-id)))
    (var-set next-sponsorship-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-milestone-id)
  (let ((current-id (var-get next-milestone-id)))
    (var-set next-milestone-id (+ current-id u1))
    current-id
  )
)

;; Public functions

;; Register a new sponsor
(define-public (register-sponsor)
  (let (
    (sponsor tx-sender)
    (existing (map-get? sponsors sponsor))
  )
    (if (is-some existing)
      err-already-exists
      (begin
        (map-set sponsors sponsor {
          registered-at: stacks-block-height,
          total-contributed: u0,
          active-sponsorships: u0,
          is-active: true
        })
        (ok true)
      )
    )
  )
)

;; Register a new child (admin only)
(define-public (register-child (name (string-ascii 50)) (age uint) (education-level uint) (guardian-contact (string-ascii 100)))
  (let (
    (child-id (increment-child-id))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or (is-eq education-level education-level-primary)
                   (or (is-eq education-level education-level-secondary)
                       (is-eq education-level education-level-tertiary))) err-invalid-status)
    (map-set children child-id {
      name: name,
      age: age,
      education-level: education-level,
      current-grade: u0,
      total-funds-received: u0,
      available-balance: u0,
      status: status-active,
      registered-at: stacks-block-height,
      guardian-contact: guardian-contact
    })
    (map-set child-balances child-id u0)
    (map-set child-milestone-count child-id u0)
    (ok child-id)
  )
)

;; Sponsor a child with funds
(define-public (sponsor-child (child-id uint) (amount uint))
  (let (
    (sponsor tx-sender)
    (sponsorship-id (increment-sponsorship-id))
    (child (unwrap! (map-get? children child-id) err-not-found))
    (sponsor-info (unwrap! (map-get? sponsors sponsor) err-unauthorized))
    (current-balance (get-child-balance child-id))
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (is-eq (get status child) status-active) err-not-active)
    (asserts! (get is-active sponsor-info) err-unauthorized)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? amount sponsor (as-contract tx-sender)))
    
    ;; Create sponsorship record
    (map-set sponsorships sponsorship-id {
      sponsor: sponsor,
      child-id: child-id,
      amount-pledged: amount,
      amount-released: u0,
      start-block: stacks-block-height,
      is-active: true
    })
    
    ;; Update sponsor stats
    (map-set sponsors sponsor
      (merge sponsor-info {
        total-contributed: (+ (get total-contributed sponsor-info) amount),
        active-sponsorships: (+ (get active-sponsorships sponsor-info) u1)
      })
    )
    
    ;; Update child balance
    (map-set child-balances child-id (+ current-balance amount))
    
    ;; Update child record
    (map-set children child-id
      (merge child {
        available-balance: (+ (get available-balance child) amount)
      })
    )
    
    ;; Track sponsor-child relationship
    (map-set sponsor-child-map { sponsor: sponsor, child-id: child-id } sponsorship-id)
    
    ;; Update global stats
    (var-set total-funds-deposited (+ (var-get total-funds-deposited) amount))
    
    (ok sponsorship-id)
  )
)

;; Create a milestone for a child
(define-public (create-milestone (child-id uint) (milestone-type uint) (description (string-ascii 200)) (amount uint))
  (let (
    (milestone-id (increment-milestone-id))
    (child (unwrap! (map-get? children child-id) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (or (is-eq milestone-type milestone-enrollment)
                   (or (is-eq milestone-type milestone-grade-completion)
                       (or (is-eq milestone-type milestone-annual-progress)
                           (is-eq milestone-type milestone-graduation)))) err-invalid-status)
    
    (map-set milestones milestone-id {
      child-id: child-id,
      milestone-type: milestone-type,
      description: description,
      amount: amount,
      verified: false,
      verified-by: none,
      verified-at: none,
      created-at: stacks-block-height
    })
    
    ;; Update milestone count
    (map-set child-milestone-count child-id 
      (+ (get-child-milestone-count child-id) u1))
    
    (ok milestone-id)
  )
)

;; Verify a milestone (admin only)
(define-public (verify-milestone (milestone-id uint))
  (let (
    (milestone (unwrap! (map-get? milestones milestone-id) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get verified milestone)) err-milestone-exists)
    
    (map-set milestones milestone-id
      (merge milestone {
        verified: true,
        verified-by: (some tx-sender),
        verified-at: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

;; Release funds for verified milestone
(define-public (release-funds (milestone-id uint) (recipient principal))
  (let (
    (milestone (unwrap! (map-get? milestones milestone-id) err-not-found))
    (child-id (get child-id milestone))
    (amount (get amount milestone))
    (child (unwrap! (map-get? children child-id) err-not-found))
    (current-balance (get-child-balance child-id))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get verified milestone) err-unauthorized)
    (asserts! (>= current-balance amount) err-insufficient-funds)
    
    ;; Transfer funds from contract to recipient
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    
    ;; Update child balance
    (map-set child-balances child-id (- current-balance amount))
    
    ;; Update child record
    (map-set children child-id
      (merge child {
        total-funds-received: (+ (get total-funds-received child) amount),
        available-balance: (- (get available-balance child) amount)
      })
    )
    
    ;; Update global stats
    (var-set total-funds-released (+ (var-get total-funds-released) amount))
    
    (ok true)
  )
)

;; Update child status
(define-public (update-child-status (child-id uint) (new-status uint))
  (let (
    (child (unwrap! (map-get? children child-id) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (or (is-eq new-status status-active)
                   (or (is-eq new-status status-inactive)
                       (is-eq new-status status-graduated))) err-invalid-status)
    
    (map-set children child-id
      (merge child { status: new-status })
    )
    
    (ok true)
  )
)

;; Update child education progress
(define-public (update-child-grade (child-id uint) (new-grade uint))
  (let (
    (child (unwrap! (map-get? children child-id) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set children child-id
      (merge child { current-grade: new-grade })
    )
    
    (ok true)
  )
)

;; Deactivate sponsor
(define-public (deactivate-sponsor)
  (let (
    (sponsor tx-sender)
    (sponsor-info (unwrap! (map-get? sponsors sponsor) err-not-found))
  )
    (map-set sponsors sponsor
      (merge sponsor-info { is-active: false })
    )
    
    (ok true)
  )
)

;; Reactivate sponsor
(define-public (reactivate-sponsor)
  (let (
    (sponsor tx-sender)
    (sponsor-info (unwrap! (map-get? sponsors sponsor) err-not-found))
  )
    (map-set sponsors sponsor
      (merge sponsor-info { is-active: true })
    )
    
    (ok true)
  )
)

;; Emergency withdrawal (admin only)
(define-public (emergency-withdraw (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (ok true)
  )
)

;; title: sponsorship-manager
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

