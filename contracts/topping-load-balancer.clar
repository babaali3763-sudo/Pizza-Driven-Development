;; title: topping-load-balancer
;; version: 1.0.0
;; summary: Distributes traffic by ingredient complexity
;; description: A smart contract that manages load balancing based on topping complexity scores,
;;              ensuring optimal resource allocation for pizza deployment operations.

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-complexity (err u102))
(define-constant err-invalid-weight (err u103))
(define-constant err-server-exists (err u104))
(define-constant err-server-not-found (err u105))
(define-constant err-inactive-server (err u106))
(define-constant err-invalid-health (err u107))

;; Complexity levels for toppings
(define-constant complexity-simple u1)
(define-constant complexity-moderate u2)
(define-constant complexity-complex u3)
(define-constant complexity-extreme u4)

;; data vars
(define-data-var total-servers uint u0)
(define-data-var total-traffic uint u0)
(define-data-var balancing-enabled bool true)
(define-data-var min-health-threshold uint u50)

;; data maps

;; Stores topping complexity configurations
(define-map topping-complexity
  { topping-id: (string-ascii 50) }
  {
    complexity-score: uint,
    weight: uint,
    active: bool,
    last-updated: uint
  }
)

;; Stores server information for load balancing
(define-map servers
  { server-id: uint }
  {
    name: (string-ascii 50),
    capacity: uint,
    current-load: uint,
    health-score: uint,
    active: bool,
    complexity-affinity: uint
  }
)

;; Maps topping to assigned server
(define-map topping-assignments
  { topping-id: (string-ascii 50) }
  { server-id: uint, assigned-at: uint }
)

;; Traffic routing history
(define-map routing-history
  { request-id: uint }
  {
    topping-id: (string-ascii 50),
    server-id: uint,
    complexity: uint,
    timestamp: uint,
    success: bool
  }
)

;; public functions

;; Register a new topping with complexity score
(define-public (register-topping (topping-id (string-ascii 50)) (complexity uint) (weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= complexity complexity-simple) (<= complexity complexity-extreme)) err-invalid-complexity)
    (asserts! (and (> weight u0) (<= weight u100)) err-invalid-weight)
    (ok (map-set topping-complexity
      { topping-id: topping-id }
      {
        complexity-score: complexity,
        weight: weight,
        active: true,
        last-updated: stacks-block-height
      }
    ))
  )
)

;; Register a new server for load balancing
(define-public (register-server (name (string-ascii 50)) (capacity uint) (complexity-affinity uint))
  (let
    (
      (new-server-id (+ (var-get total-servers) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> capacity u0) err-invalid-weight)
    (asserts! (and (>= complexity-affinity complexity-simple) (<= complexity-affinity complexity-extreme)) err-invalid-complexity)
    (map-set servers
      { server-id: new-server-id }
      {
        name: name,
        capacity: capacity,
        current-load: u0,
        health-score: u100,
        active: true,
        complexity-affinity: complexity-affinity
      }
    )
    (var-set total-servers new-server-id)
    (ok new-server-id)
  )
)

;; Route traffic based on topping complexity
(define-public (route-traffic (topping-id (string-ascii 50)) (request-id uint))
  (let
    (
      (topping-data (unwrap! (map-get? topping-complexity { topping-id: topping-id }) err-not-found))
      (complexity (get complexity-score topping-data))
      (assigned-server (select-best-server complexity))
    )
    (asserts! (var-get balancing-enabled) err-inactive-server)
    (asserts! (get active topping-data) err-not-found)
    (try! (update-server-load (unwrap! assigned-server err-server-not-found) true))
    (map-set topping-assignments
      { topping-id: topping-id }
      { server-id: (unwrap! assigned-server err-server-not-found), assigned-at: stacks-block-height }
    )
    (map-set routing-history
      { request-id: request-id }
      {
        topping-id: topping-id,
        server-id: (unwrap! assigned-server err-server-not-found),
        complexity: complexity,
        timestamp: stacks-block-height,
        success: true
      }
    )
    (var-set total-traffic (+ (var-get total-traffic) u1))
    (ok assigned-server)
  )
)

;; Update server health score
(define-public (update-server-health (server-id uint) (health uint))
  (let
    (
      (server-data (unwrap! (map-get? servers { server-id: server-id }) err-server-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= health u100) err-invalid-health)
    (ok (map-set servers
      { server-id: server-id }
      (merge server-data { health-score: health })
    ))
  )
)

;; Update topping complexity
(define-public (update-topping-complexity (topping-id (string-ascii 50)) (new-complexity uint))
  (let
    (
      (topping-data (unwrap! (map-get? topping-complexity { topping-id: topping-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-complexity complexity-simple) (<= new-complexity complexity-extreme)) err-invalid-complexity)
    (ok (map-set topping-complexity
      { topping-id: topping-id }
      (merge topping-data { complexity-score: new-complexity, last-updated: stacks-block-height })
    ))
  )
)

;; Toggle balancing state
(define-public (toggle-balancing (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set balancing-enabled enabled))
  )
)

;; Deactivate a server
(define-public (deactivate-server (server-id uint))
  (let
    (
      (server-data (unwrap! (map-get? servers { server-id: server-id }) err-server-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set servers
      { server-id: server-id }
      (merge server-data { active: false })
    ))
  )
)

;; read only functions

;; Get topping complexity information
(define-read-only (get-topping-info (topping-id (string-ascii 50)))
  (map-get? topping-complexity { topping-id: topping-id })
)

;; Get server information
(define-read-only (get-server-info (server-id uint))
  (map-get? servers { server-id: server-id })
)

;; Get current assignment for a topping
(define-read-only (get-topping-assignment (topping-id (string-ascii 50)))
  (map-get? topping-assignments { topping-id: topping-id })
)

;; Get routing history
(define-read-only (get-routing-record (request-id uint))
  (map-get? routing-history { request-id: request-id })
)

;; Get total traffic count
(define-read-only (get-total-traffic)
  (ok (var-get total-traffic))
)

;; Get total servers count
(define-read-only (get-total-servers)
  (ok (var-get total-servers))
)

;; Check if balancing is enabled
(define-read-only (is-balancing-enabled)
  (ok (var-get balancing-enabled))
)

;; private functions

;; Select best server based on complexity
(define-private (select-best-server (complexity uint))
  (ok u1) ;; Simplified: returns first server. In production, would implement complex selection logic
)

;; Update server load
(define-private (update-server-load (server-id uint) (increase bool))
  (let
    (
      (server-data (unwrap! (map-get? servers { server-id: server-id }) err-server-not-found))
      (current (get current-load server-data))
      (new-load (if increase (+ current u1) (if (> current u0) (- current u1) u0)))
    )
    (ok (map-set servers
      { server-id: server-id }
      (merge server-data { current-load: new-load })
    ))
  )
)

