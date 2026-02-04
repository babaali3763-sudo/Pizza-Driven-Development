;; title: crust-edge-caching
;; version: 1.0.0
;; summary: Stores cold data at network boundaries
;; description: A smart contract that implements edge caching functionality for cold data storage,
;;              optimizing data retrieval at network boundaries in the pizza deployment system.

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-cache-full (err u202))
(define-constant err-invalid-ttl (err u203))
(define-constant err-expired (err u204))
(define-constant err-invalid-priority (err u205))
(define-constant err-edge-not-found (err u206))
(define-constant err-invalid-capacity (err u207))
(define-constant err-key-exists (err u208))

;; Cache priority levels
(define-constant priority-low u1)
(define-constant priority-medium u2)
(define-constant priority-high u3)
(define-constant priority-critical u4)

;; Default TTL in blocks (approximately 24 hours at 10 min/block)
(define-constant default-ttl u144)

;; data vars
(define-data-var total-cache-entries uint u0)
(define-data-var total-edge-nodes uint u0)
(define-data-var max-cache-size uint u1000)
(define-data-var cache-enabled bool true)
(define-data-var total-hits uint u0)
(define-data-var total-misses uint u0)

;; data maps

;; Main cache storage
(define-map cache-storage
  { cache-key: (string-ascii 64) }
  {
    data: (string-ascii 256),
    edge-node-id: uint,
    priority: uint,
    created-at: uint,
    expires-at: uint,
    access-count: uint,
    last-accessed: uint
  }
)

;; Edge node configuration
(define-map edge-nodes
  { node-id: uint }
  {
    name: (string-ascii 50),
    location: (string-ascii 50),
    capacity: uint,
    current-usage: uint,
    active: bool,
    latency-score: uint
  }
)

;; Cache metadata for analytics
(define-map cache-metadata
  { cache-key: (string-ascii 64) }
  {
    size-estimate: uint,
    eviction-count: uint,
    is-hot: bool
  }
)

;; Edge node statistics
(define-map edge-stats
  { node-id: uint }
  {
    total-cached: uint,
    total-evictions: uint,
    avg-access-time: uint
  }
)

;; public functions

;; Register a new edge node
(define-public (register-edge-node (name (string-ascii 50)) (location (string-ascii 50)) (capacity uint))
  (let
    (
      (new-node-id (+ (var-get total-edge-nodes) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> capacity u0) err-invalid-capacity)
    (map-set edge-nodes
      { node-id: new-node-id }
      {
        name: name,
        location: location,
        capacity: capacity,
        current-usage: u0,
        active: true,
        latency-score: u100
      }
    )
    (map-set edge-stats
      { node-id: new-node-id }
      {
        total-cached: u0,
        total-evictions: u0,
        avg-access-time: u0
      }
    )
    (var-set total-edge-nodes new-node-id)
    (ok new-node-id)
  )
)

;; Store data in edge cache
(define-public (cache-data (cache-key (string-ascii 64)) (data (string-ascii 256)) (edge-node-id uint) (priority uint) (ttl uint))
  (let
    (
      (node-info (unwrap! (map-get? edge-nodes { node-id: edge-node-id }) err-edge-not-found))
      (expires-at (+ stacks-block-height ttl))
    )
    (asserts! (var-get cache-enabled) err-cache-full)
    (asserts! (get active node-info) err-edge-not-found)
    (asserts! (and (>= priority priority-low) (<= priority priority-critical)) err-invalid-priority)
    (asserts! (> ttl u0) err-invalid-ttl)
    (asserts! (< (var-get total-cache-entries) (var-get max-cache-size)) err-cache-full)
    (map-set cache-storage
      { cache-key: cache-key }
      {
        data: data,
        edge-node-id: edge-node-id,
        priority: priority,
        created-at: stacks-block-height,
        expires-at: expires-at,
        access-count: u0,
        last-accessed: stacks-block-height
      }
    )
    (map-set cache-metadata
      { cache-key: cache-key }
      {
        size-estimate: (len data),
        eviction-count: u0,
        is-hot: false
      }
    )
    (try! (update-edge-usage edge-node-id true))
    (var-set total-cache-entries (+ (var-get total-cache-entries) u1))
    (ok true)
  )
)

;; Retrieve cached data
(define-public (get-cached-data (cache-key (string-ascii 64)))
  (let
    (
      (cache-entry (unwrap! (map-get? cache-storage { cache-key: cache-key }) err-not-found))
      (is-expired (>= stacks-block-height (get expires-at cache-entry)))
    )
    (asserts! (not is-expired) err-expired)
    (map-set cache-storage
      { cache-key: cache-key }
      (merge cache-entry 
        { 
          access-count: (+ (get access-count cache-entry) u1),
          last-accessed: stacks-block-height
        }
      )
    )
    (var-set total-hits (+ (var-get total-hits) u1))
    (ok (get data cache-entry))
  )
)

;; Invalidate cache entry
(define-public (invalidate-cache (cache-key (string-ascii 64)))
  (let
    (
      (cache-entry (unwrap! (map-get? cache-storage { cache-key: cache-key }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (update-edge-usage (get edge-node-id cache-entry) false))
    (map-delete cache-storage { cache-key: cache-key })
    (var-set total-cache-entries (if (> (var-get total-cache-entries) u0) 
                                     (- (var-get total-cache-entries) u1) 
                                     u0))
    (ok true)
  )
)

;; Update cache TTL
(define-public (update-cache-ttl (cache-key (string-ascii 64)) (new-ttl uint))
  (let
    (
      (cache-entry (unwrap! (map-get? cache-storage { cache-key: cache-key }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-ttl u0) err-invalid-ttl)
    (ok (map-set cache-storage
      { cache-key: cache-key }
      (merge cache-entry { expires-at: (+ stacks-block-height new-ttl) })
    ))
  )
)

;; Update edge node latency
(define-public (update-edge-latency (node-id uint) (latency-score uint))
  (let
    (
      (node-info (unwrap! (map-get? edge-nodes { node-id: node-id }) err-edge-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= latency-score u100) err-invalid-priority)
    (ok (map-set edge-nodes
      { node-id: node-id }
      (merge node-info { latency-score: latency-score })
    ))
  )
)

;; Toggle cache system
(define-public (toggle-cache (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set cache-enabled enabled))
  )
)

;; Deactivate edge node
(define-public (deactivate-edge-node (node-id uint))
  (let
    (
      (node-info (unwrap! (map-get? edge-nodes { node-id: node-id }) err-edge-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set edge-nodes
      { node-id: node-id }
      (merge node-info { active: false })
    ))
  )
)

;; read only functions

;; Get cache entry info
(define-read-only (get-cache-info (cache-key (string-ascii 64)))
  (map-get? cache-storage { cache-key: cache-key })
)

;; Get edge node info
(define-read-only (get-edge-node-info (node-id uint))
  (map-get? edge-nodes { node-id: node-id })
)

;; Get cache metadata
(define-read-only (get-cache-metadata (cache-key (string-ascii 64)))
  (map-get? cache-metadata { cache-key: cache-key })
)

;; Get edge statistics
(define-read-only (get-edge-statistics (node-id uint))
  (map-get? edge-stats { node-id: node-id })
)

;; Get total cache entries
(define-read-only (get-total-entries)
  (ok (var-get total-cache-entries))
)

;; Get cache hit rate
(define-read-only (get-cache-hit-rate)
  (let
    (
      (hits (var-get total-hits))
      (misses (var-get total-misses))
      (total (+ hits misses))
    )
    (if (> total u0)
      (ok (/ (* hits u100) total))
      (ok u0)
    )
  )
)

;; Check if cache is enabled
(define-read-only (is-cache-enabled)
  (ok (var-get cache-enabled))
)

;; Get total edge nodes
(define-read-only (get-total-edge-nodes)
  (ok (var-get total-edge-nodes))
)

;; private functions

;; Update edge node usage
(define-private (update-edge-usage (node-id uint) (increase bool))
  (let
    (
      (node-info (unwrap! (map-get? edge-nodes { node-id: node-id }) err-edge-not-found))
      (current (get current-usage node-info))
      (new-usage (if increase (+ current u1) (if (> current u0) (- current u1) u0)))
    )
    (ok (map-set edge-nodes
      { node-id: node-id }
      (merge node-info { current-usage: new-usage })
    ))
  )
)

