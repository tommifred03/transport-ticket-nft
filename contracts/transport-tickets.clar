;; Transport Ticket NFT System
;; A blockchain-based public transport ticketing system using NFTs to prevent counterfeits

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-ticket-not-found (err u102))
(define-constant err-ticket-already-used (err u103))
(define-constant err-ticket-expired (err u104))
(define-constant err-invalid-route (err u105))
(define-constant err-route-not-active (err u106))
(define-constant err-invalid-transfer (err u107))
(define-constant err-route-exists (err u108))
(define-constant err-invalid-price (err u109))
(define-constant err-invalid-time (err u110))
(define-constant err-not-ticket-owner (err u111))
(define-constant err-ticket-not-valid (err u112))

;; Data Variables
(define-data-var ticket-counter uint u0)
(define-data-var route-counter uint u0)
(define-data-var total-revenue uint u0)
(define-data-var contract-initialized bool false)

;; Data Maps
(define-map tickets
  uint
  {
    owner: principal,
    route-id: uint,
    departure-time: uint,
    expiry-time: uint,
    seat-number: uint,
    ticket-type: (string-ascii 20),
    is-used: bool,
    mint-timestamp: uint,
    validator: (optional principal)
  }
)

(define-map routes
  uint
  {
    origin: (string-ascii 40),
    destination: (string-ascii 40),
    price: uint,
    is-active: bool,
    tickets-sold: uint
  }
)

(define-map operators principal bool)
(define-map ticket-ownership principal (list 200 uint))
(define-map route-names (string-ascii 100) uint)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-operator (address principal))
  (default-to false (map-get? operators address))
)

(define-private (is-route-valid (route-id uint))
  (is-some (map-get? routes route-id))
)

(define-private (add-ticket-to-owner (ticket-id uint) (owner principal))
  (let
    (
      (current-tickets (default-to (list) (map-get? ticket-ownership owner)))
    )
    (map-set ticket-ownership owner (unwrap-panic (as-max-len? (append current-tickets ticket-id) u200)))
  )
)

;; Public Functions - Administrative
(define-public (initialize)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (var-get contract-initialized)) err-not-authorized)
    (var-set contract-initialized true)
    (map-set operators contract-owner true)
    (ok true)
  )
)

(define-public (add-operator (operator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (map-set operators operator true)
    (ok true)
  )
)

(define-public (remove-operator (operator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (is-eq operator contract-owner)) err-not-authorized)
    (map-set operators operator false)
    (ok true)
  )
)

(define-public (add-route (origin (string-ascii 40)) (destination (string-ascii 40)) (price uint))
  (let
    (
      (route-id (+ (var-get route-counter) u1))
      (route-key (unwrap-panic (as-max-len? (concat origin (concat "-" destination)) u100)))
    )
    (asserts! (or (is-contract-owner) (is-operator tx-sender)) err-not-authorized)
    (asserts! (> price u0) err-invalid-price)
    (asserts! (is-none (map-get? route-names route-key)) err-route-exists)
    (map-set routes route-id {
      origin: origin,
      destination: destination,
      price: price,
      is-active: true,
      tickets-sold: u0
    })
    (map-set route-names route-key route-id)
    (var-set route-counter route-id)
    (ok route-id)
  )
)

(define-public (update-route-status (route-id uint) (active bool))
  (let
    (
      (route (unwrap! (map-get? routes route-id) err-invalid-route))
    )
    (asserts! (or (is-contract-owner) (is-operator tx-sender)) err-not-authorized)
    (map-set routes route-id (merge route { is-active: active }))
    (ok true)
  )
)

(define-public (set-route-price (route-id uint) (new-price uint))
  (let
    (
      (route (unwrap! (map-get? routes route-id) err-invalid-route))
    )
    (asserts! (or (is-contract-owner) (is-operator tx-sender)) err-not-authorized)
    (asserts! (> new-price u0) err-invalid-price)
    (map-set routes route-id (merge route { price: new-price }))
    (ok true)
  )
)

;; Public Functions - Ticketing
(define-public (mint-ticket 
  (passenger principal) 
  (route-id uint) 
  (departure-time uint) 
  (validity-hours uint)
  (seat-number uint)
  (ticket-type (string-ascii 20))
)
  (let
    (
      (ticket-id (+ (var-get ticket-counter) u1))
      (route (unwrap! (map-get? routes route-id) err-invalid-route))
      (expiry-time (+ departure-time (* validity-hours u3600)))
      (current-time burn-block-height)
    )
    (asserts! (is-operator tx-sender) err-not-authorized)
    (asserts! (get is-active route) err-route-not-active)
    (asserts! (> departure-time current-time) err-invalid-time)
    (asserts! (> validity-hours u0) err-invalid-time)
    (map-set tickets ticket-id {
      owner: passenger,
      route-id: route-id,
      departure-time: departure-time,
      expiry-time: expiry-time,
      seat-number: seat-number,
      ticket-type: ticket-type,
      is-used: false,
      mint-timestamp: current-time,
      validator: none
    })
    (add-ticket-to-owner ticket-id passenger)
    (map-set routes route-id (merge route { tickets-sold: (+ (get tickets-sold route) u1) }))
    (var-set ticket-counter ticket-id)
    (var-set total-revenue (+ (var-get total-revenue) (get price route)))
    (ok ticket-id)
  )
)

(define-public (validate-ticket (ticket-id uint))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
      (current-time burn-block-height)
    )
    (asserts! (is-operator tx-sender) err-not-authorized)
    (asserts! (not (get is-used ticket)) err-ticket-already-used)
    (asserts! (<= current-time (get expiry-time ticket)) err-ticket-expired)
    (asserts! (>= current-time (get departure-time ticket)) err-ticket-not-valid)
    (ok {
      valid: true,
      owner: (get owner ticket),
      route-id: (get route-id ticket),
      seat-number: (get seat-number ticket)
    })
  )
)

(define-public (use-ticket (ticket-id uint))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
      (current-time burn-block-height)
    )
    (asserts! (is-operator tx-sender) err-not-authorized)
    (asserts! (not (get is-used ticket)) err-ticket-already-used)
    (asserts! (<= current-time (get expiry-time ticket)) err-ticket-expired)
    (asserts! (>= current-time (get departure-time ticket)) err-ticket-not-valid)
    (map-set tickets ticket-id (merge ticket { 
      is-used: true,
      validator: (some tx-sender)
    }))
    (ok true)
  )
)

(define-public (transfer-ticket (ticket-id uint) (new-owner principal))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
      (current-time burn-block-height)
    )
    (asserts! (is-eq tx-sender (get owner ticket)) err-not-ticket-owner)
    (asserts! (not (get is-used ticket)) err-ticket-already-used)
    (asserts! (> (get expiry-time ticket) current-time) err-ticket-expired)
    (map-set tickets ticket-id (merge ticket { owner: new-owner }))
    (add-ticket-to-owner ticket-id new-owner)
    (ok true)
  )
)

(define-public (cancel-ticket (ticket-id uint))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-ticket-not-found))
    )
    (asserts! (or (is-operator tx-sender) (is-eq tx-sender (get owner ticket))) err-not-authorized)
    (asserts! (not (get is-used ticket)) err-ticket-already-used)
    (map-set tickets ticket-id (merge ticket { is-used: true }))
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-ticket-details (ticket-id uint))
  (map-get? tickets ticket-id)
)

(define-read-only (get-route-info (route-id uint))
  (map-get? routes route-id)
)

(define-read-only (is-ticket-valid (ticket-id uint))
  (let
    (
      (current-time burn-block-height)
    )
    (match (map-get? tickets ticket-id)
      ticket
        (and
          (not (get is-used ticket))
          (<= current-time (get expiry-time ticket))
          (>= current-time (get departure-time ticket))
        )
      false
    )
  )
)

(define-read-only (get-operator-status (address principal))
  (default-to false (map-get? operators address))
)

(define-read-only (get-total-tickets-minted)
  (var-get ticket-counter)
)

(define-read-only (get-total-routes)
  (var-get route-counter)
)

(define-read-only (get-total-revenue)
  (var-get total-revenue)
)

(define-read-only (get-passenger-tickets (passenger principal))
  (default-to (list) (map-get? ticket-ownership passenger))
)

(define-read-only (get-contract-owner)
  contract-owner
)

(define-read-only (is-contract-initialized)
  (var-get contract-initialized)
)

(define-read-only (get-route-by-name (origin (string-ascii 40)) (destination (string-ascii 40)))
  (let
    (
      (route-key (unwrap-panic (as-max-len? (concat origin (concat "-" destination)) u100)))
    )
    (map-get? route-names route-key)
  )
)

(define-read-only (get-ticket-count-for-route (route-id uint))
  (match (map-get? routes route-id)
    route (some (get tickets-sold route))
    none
  )
)

(define-read-only (check-ticket-ownership (ticket-id uint) (address principal))
  (match (map-get? tickets ticket-id)
    ticket (is-eq (get owner ticket) address)
    false
  )
)

(define-read-only (get-ticket-expiry (ticket-id uint))
  (match (map-get? tickets ticket-id)
    ticket (some (get expiry-time ticket))
    none
  )
)

(define-read-only (get-ticket-route (ticket-id uint))
  (match (map-get? tickets ticket-id)
    ticket (some (get route-id ticket))
    none
  )
)

(define-read-only (is-route-active (route-id uint))
  (match (map-get? routes route-id)
    route (get is-active route)
    false
  )
)

(define-read-only (get-route-price (route-id uint))
  (match (map-get? routes route-id)
    route (some (get price route))
    none
  )
)

;; title: transport-tickets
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

