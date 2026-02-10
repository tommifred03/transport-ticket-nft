;; Transit Tickets NFT Smart Contract
;; A blockchain-powered public transport ticketing system with fraud-proof validation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-ticket-not-found (err u102))
(define-constant err-ticket-expired (err u103))
(define-constant err-ticket-already-used (err u104))
(define-constant err-invalid-route (err u105))
(define-constant err-insufficient-payment (err u106))
(define-constant err-ticket-not-owner (err u107))
(define-constant err-route-inactive (err u108))
(define-constant err-invalid-ticket-type (err u109))
(define-constant err-operator-exists (err u110))
(define-constant err-route-exists (err u111))
(define-constant err-transfer-disabled (err u112))
(define-constant err-refund-window-closed (err u113))

;; Data Variables
(define-data-var ticket-id-nonce uint u0)
(define-data-var route-id-nonce uint u0)
(define-data-var total-revenue uint u0)
(define-data-var refund-window-blocks uint u144) ;; ~24 hours
(define-data-var transfer-enabled bool false)

;; Ticket Types
(define-constant ticket-type-single u1)
(define-constant ticket-type-daily u2)
(define-constant ticket-type-weekly u3)
(define-constant ticket-type-monthly u4)

;; Passenger Categories
(define-constant category-adult u1)
(define-constant category-student u2)
(define-constant category-senior u3)
(define-constant category-child u4)

;; Data Maps

;; Authorized transport operators
(define-map authorized-operators principal bool)

;; Route configurations
(define-map routes
  uint
  {
    route-name: (string-ascii 50),
    origin: (string-ascii 50),
    destination: (string-ascii 50),
    zone-level: uint,
    base-price: uint,
    is-active: bool,
    tickets-sold: uint,
    total-revenue: uint
  }
)

;; Ticket NFT data
(define-map tickets
  uint
  {
    owner: principal,
    route-id: uint,
    ticket-type: uint,
    passenger-category: uint,
    issue-block: uint,
    expiry-block: uint,
    purchase-price: uint,
    is-used: bool,
    usage-count: uint,
    max-usage: uint,
    is-valid: bool
  }
)

;; Ticket ownership tracking
(define-map ticket-ownership
  { ticket-id: uint }
  { owner: principal }
)

;; Validation history
(define-map validation-records
  { ticket-id: uint, validation-index: uint }
  {
    validator: principal,
    validation-block: uint,
    route-id: uint,
    success: bool
  }
)

;; Validation count per ticket
(define-map ticket-validation-count uint uint)

;; Operator statistics
(define-map operator-stats
  principal
  {
    tickets-minted: uint,
    revenue-generated: uint
  }
)

;; Passenger ticket holdings
(define-map passenger-tickets
  { passenger: principal, index: uint }
  { ticket-id: uint }
)

(define-map passenger-ticket-count principal uint)

;; Revenue tracking by route
(define-map route-daily-revenue
  { route-id: uint, day: uint }
  { amount: uint }
)

;; Private Functions

(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-operator (operator principal))
  (default-to false (map-get? authorized-operators operator))
)

(define-private (calculate-ticket-price (route-id uint) (ticket-type uint) (category uint))
  (let
    (
      (route-data (unwrap! (map-get? routes route-id) u0))
      (base-price (get base-price route-data))
      (type-multiplier (if (is-eq ticket-type ticket-type-single)
                          u1
                          (if (is-eq ticket-type ticket-type-daily)
                              u3
                              (if (is-eq ticket-type ticket-type-weekly)
                                  u15
                                  u50))))
      (category-discount (if (is-eq category category-adult)
                            u100
                            (if (is-eq category category-student)
                                u70
                                (if (is-eq category category-senior)
                                    u60
                                    u50))))
    )
    (/ (* (* base-price type-multiplier) category-discount) u100)
  )
)

(define-private (get-max-usage-for-type (ticket-type uint))
  (if (is-eq ticket-type ticket-type-single)
      u1
      (if (is-eq ticket-type ticket-type-daily)
          u20
          (if (is-eq ticket-type ticket-type-weekly)
              u150
              u600)))
)

(define-private (get-validity-blocks-for-type (ticket-type uint))
  (if (is-eq ticket-type ticket-type-single)
      u144  ;; ~24 hours
      (if (is-eq ticket-type ticket-type-daily)
          u144
          (if (is-eq ticket-type ticket-type-weekly)
              u1008  ;; ~7 days
              u4320))) ;; ~30 days
)

(define-private (increment-ticket-nonce)
  (let ((current-id (var-get ticket-id-nonce)))
    (var-set ticket-id-nonce (+ current-id u1))
    current-id)
)

(define-private (increment-route-nonce)
  (let ((current-id (var-get route-id-nonce)))
    (var-set route-id-nonce (+ current-id u1))
    current-id)
)

;; Public Functions - Administrative

(define-public (add-operator (operator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (is-authorized-operator operator)) err-operator-exists)
    (map-set authorized-operators operator true)
    (map-set operator-stats operator { tickets-minted: u0, revenue-generated: u0 })
    (ok true)
  )
)

(define-public (remove-operator (operator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (map-delete authorized-operators operator)
    (ok true)
  )
)

(define-public (create-route (route-name (string-ascii 50)) (origin (string-ascii 50)) (destination (string-ascii 50)) (zone-level uint) (base-price uint))
  (let
    (
      (new-route-id (increment-route-nonce))
    )
    (asserts! (is-authorized-operator tx-sender) err-not-authorized)
    (map-set routes new-route-id
      {
        route-name: route-name,
        origin: origin,
        destination: destination,
        zone-level: zone-level,
        base-price: base-price,
        is-active: true,
        tickets-sold: u0,
        total-revenue: u0
      }
    )
    (ok new-route-id)
  )
)

(define-public (update-route-status (route-id uint) (is-active bool))
  (let
    (
      (route-data (unwrap! (map-get? routes route-id) err-invalid-route))
    )
    (asserts! (is-authorized-operator tx-sender) err-not-authorized)
    (map-set routes route-id (merge route-data { is-active: is-active }))
    (ok true)
  )
)

(define-public (update-route-price (route-id uint) (new-price uint))
  (let
    (
      (route-data (unwrap! (map-get? routes route-id) err-invalid-route))
    )
    (asserts! (is-authorized-operator tx-sender) err-not-authorized)
    (map-set routes route-id (merge route-data { base-price: new-price }))
    (ok true)
  )
)

(define-public (set-refund-window (blocks uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set refund-window-blocks blocks)
    (ok true)
  )
)

(define-public (toggle-transfer-enabled)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set transfer-enabled (not (var-get transfer-enabled)))
    (ok (var-get transfer-enabled))
  )
)

;; Public Functions - Ticket Operations

(define-public (mint-ticket (passenger principal) (route-id uint) (ticket-type uint) (category uint) (payment uint))
  (let
    (
      (new-ticket-id (increment-ticket-nonce))
      (route-data (unwrap! (map-get? routes route-id) err-invalid-route))
      (calculated-price (calculate-ticket-price route-id ticket-type category))
      (validity-blocks (get-validity-blocks-for-type ticket-type))
      (max-usage (get-max-usage-for-type ticket-type))
      (current-block stacks-block-height)
      (expiry-block (+ current-block validity-blocks))
      (operator-data (default-to { tickets-minted: u0, revenue-generated: u0 } (map-get? operator-stats tx-sender)))
      (current-day (/ stacks-block-height u144))
      (daily-rev (default-to u0 (get amount (map-get? route-daily-revenue { route-id: route-id, day: current-day }))))
    )
    (asserts! (is-authorized-operator tx-sender) err-not-authorized)
    (asserts! (get is-active route-data) err-route-inactive)
    (asserts! (>= payment calculated-price) err-insufficient-payment)
    (asserts! (or (is-eq ticket-type ticket-type-single)
                  (or (is-eq ticket-type ticket-type-daily)
                      (or (is-eq ticket-type ticket-type-weekly)
                          (is-eq ticket-type ticket-type-monthly))))
              err-invalid-ticket-type)
    
    ;; Create ticket
    (map-set tickets new-ticket-id
      {
        owner: passenger,
        route-id: route-id,
        ticket-type: ticket-type,
        passenger-category: category,
        issue-block: current-block,
        expiry-block: expiry-block,
        purchase-price: calculated-price,
        is-used: false,
        usage-count: u0,
        max-usage: max-usage,
        is-valid: true
      }
    )
    
    ;; Set ownership
    (map-set ticket-ownership { ticket-id: new-ticket-id } { owner: passenger })
    
    ;; Update passenger holdings
    (let ((passenger-count (default-to u0 (map-get? passenger-ticket-count passenger))))
      (map-set passenger-tickets { passenger: passenger, index: passenger-count } { ticket-id: new-ticket-id })
      (map-set passenger-ticket-count passenger (+ passenger-count u1))
    )
    
    ;; Update route statistics
    (map-set routes route-id (merge route-data 
      { 
        tickets-sold: (+ (get tickets-sold route-data) u1),
        total-revenue: (+ (get total-revenue route-data) calculated-price)
      }
    ))
    
    ;; Update operator statistics
    (map-set operator-stats tx-sender
      {
        tickets-minted: (+ (get tickets-minted operator-data) u1),
        revenue-generated: (+ (get revenue-generated operator-data) calculated-price)
      }
    )
    
    ;; Update daily revenue
    (map-set route-daily-revenue { route-id: route-id, day: current-day } { amount: (+ daily-rev calculated-price) })
    
    ;; Update total revenue
    (var-set total-revenue (+ (var-get total-revenue) calculated-price))
    
    (ok new-ticket-id)
  )
)

(define-public (validate-and-use-ticket (ticket-id uint))
  (let
    (
      (ticket-data (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
      (current-block stacks-block-height)
      (validation-index (default-to u0 (map-get? ticket-validation-count ticket-id)))
    )
    (asserts! (is-eq (get owner ticket-data) tx-sender) err-ticket-not-owner)
    (asserts! (get is-valid ticket-data) err-ticket-already-used)
    (asserts! (<= current-block (get expiry-block ticket-data)) err-ticket-expired)
    (asserts! (< (get usage-count ticket-data) (get max-usage ticket-data)) err-ticket-already-used)
    
    (let
      (
        (new-usage-count (+ (get usage-count ticket-data) u1))
        (is-now-used (is-eq new-usage-count (get max-usage ticket-data)))
      )
      ;; Update ticket
      (map-set tickets ticket-id (merge ticket-data 
        {
          usage-count: new-usage-count,
          is-used: is-now-used,
          is-valid: (not is-now-used)
        }
      ))
      
      ;; Record validation
      (map-set validation-records
        { ticket-id: ticket-id, validation-index: validation-index }
        {
          validator: tx-sender,
          validation-block: current-block,
          route-id: (get route-id ticket-data),
          success: true
        }
      )
      
      (map-set ticket-validation-count ticket-id (+ validation-index u1))
      
      (ok { used: is-now-used, remaining-uses: (- (get max-usage ticket-data) new-usage-count) })
    )
  )
)

(define-public (invalidate-ticket (ticket-id uint))
  (let
    (
      (ticket-data (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
    )
    (asserts! (is-authorized-operator tx-sender) err-not-authorized)
    (map-set tickets ticket-id (merge ticket-data { is-valid: false }))
    (ok true)
  )
)

(define-public (transfer-ticket (ticket-id uint) (new-owner principal))
  (let
    (
      (ticket-data (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
    )
    (asserts! (var-get transfer-enabled) err-transfer-disabled)
    (asserts! (is-eq (get owner ticket-data) tx-sender) err-ticket-not-owner)
    (asserts! (get is-valid ticket-data) err-ticket-already-used)
    (asserts! (is-eq (get usage-count ticket-data) u0) err-ticket-already-used)
    
    (map-set tickets ticket-id (merge ticket-data { owner: new-owner }))
    (map-set ticket-ownership { ticket-id: ticket-id } { owner: new-owner })
    (ok true)
  )
)

(define-public (request-refund (ticket-id uint))
  (let
    (
      (ticket-data (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
      (current-block stacks-block-height)
      (purchase-block (get issue-block ticket-data))
    )
    (asserts! (is-eq (get owner ticket-data) tx-sender) err-ticket-not-owner)
    (asserts! (is-eq (get usage-count ticket-data) u0) err-ticket-already-used)
    (asserts! (<= (- current-block purchase-block) (var-get refund-window-blocks)) err-refund-window-closed)
    
    (map-set tickets ticket-id (merge ticket-data { is-valid: false }))
    (ok (get purchase-price ticket-data))
  )
)

;; Read-Only Functions

(define-read-only (get-ticket-details (ticket-id uint))
  (map-get? tickets ticket-id)
)

(define-read-only (get-ticket-owner (ticket-id uint))
  (map-get? ticket-ownership { ticket-id: ticket-id })
)

(define-read-only (get-route-info (route-id uint))
  (map-get? routes route-id)
)

(define-read-only (is-ticket-valid (ticket-id uint))
  (match (map-get? tickets ticket-id)
    ticket-data
      (and
        (get is-valid ticket-data)
        (<= stacks-block-height (get expiry-block ticket-data))
        (< (get usage-count ticket-data) (get max-usage ticket-data))
      )
    false
  )
)

(define-read-only (get-operator-status (operator principal))
  (is-authorized-operator operator)
)

(define-read-only (get-operator-statistics (operator principal))
  (map-get? operator-stats operator)
)

(define-read-only (get-total-revenue)
  (ok (var-get total-revenue))
)

(define-read-only (get-passenger-ticket-count (passenger principal))
  (ok (default-to u0 (map-get? passenger-ticket-count passenger)))
)

(define-read-only (get-passenger-ticket-at-index (passenger principal) (index uint))
  (map-get? passenger-tickets { passenger: passenger, index: index })
)

(define-read-only (get-validation-record (ticket-id uint) (validation-index uint))
  (map-get? validation-records { ticket-id: ticket-id, validation-index: validation-index })
)

(define-read-only (get-validation-count (ticket-id uint))
  (ok (default-to u0 (map-get? ticket-validation-count ticket-id)))
)

(define-read-only (get-route-daily-revenue (route-id uint) (day uint))
  (ok (default-to u0 (get amount (map-get? route-daily-revenue { route-id: route-id, day: day }))))
)

(define-read-only (calculate-price (route-id uint) (ticket-type uint) (category uint))
  (ok (calculate-ticket-price route-id ticket-type category))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

(define-read-only (get-refund-window)
  (ok (var-get refund-window-blocks))
)

(define-read-only (is-transfer-enabled)
  (ok (var-get transfer-enabled))
)

;; title: transit-tickets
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

