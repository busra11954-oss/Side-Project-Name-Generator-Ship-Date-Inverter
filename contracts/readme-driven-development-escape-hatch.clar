;; title: readme-driven-development-escape-hatch
;; version: 1.0.0
;; summary: Detects when the README ships but the app does not
;; description: This contract monitors and flags projects where documentation
;;              quality far exceeds implementation progress. It tracks the
;;              classic anti-pattern of perfect READMEs with missing features.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-ratio (err u202))
(define-constant err-already-registered (err u203))
(define-constant err-invalid-update (err u204))

;; Threshold ratios
(define-constant danger-zone-ratio u300) ;; 3:1 documentation to code ratio
(define-constant critical-ratio u500) ;; 5:1 ratio indicates serious trouble
(define-constant escape-velocity-ratio u1000) ;; 10:1 ratio - point of no return

;; Award levels for irony
(define-constant award-none u0)
(define-constant award-bronze u1) ;; 3:1 ratio
(define-constant award-silver u2) ;; 5:1 ratio
(define-constant award-gold u3) ;; 10:1 ratio

;; Data Variables
(define-data-var total-repos uint u0)
(define-data-var total-in-danger-zone uint u0)
(define-data-var total-critical uint u0)
(define-data-var total-escaped uint u0)

;; Data Maps

;; Repository tracking
(define-map repositories
  { repo-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    readme-lines: uint,
    code-lines: uint,
    features-documented: uint,
    features-implemented: uint,
    last-readme-update: uint,
    last-code-commit: uint,
    disparity-ratio: uint,
    award-level: uint,
    registered-at: uint
  }
)

;; Repository name to ID mapping
(define-map repo-name-index
  { name: (string-ascii 100) }
  { repo-id: uint }
)

;; Owner's repositories
(define-map owner-repos
  { owner: principal }
  { repo-ids: (list 50 uint) }
)

;; Update history for tracking pattern over time
(define-map update-history
  { repo-id: uint, update-count: uint }
  {
    readme-lines-delta: int,
    code-lines-delta: int,
    timestamp: uint
  }
)

;; Disparity alerts
(define-map alerts
  { repo-id: uint }
  {
    is-flagged: bool,
    alert-level: uint,
    message: (string-ascii 200),
    flagged-at: uint
  }
)

;; Public Functions

;; Register a new repository
(define-public (register-repo (name (string-ascii 100)) (readme-lines uint) (code-lines uint))
  (let
    (
      (repo-id (+ (var-get total-repos) u1))
      (ratio (calculate-disparity-ratio readme-lines code-lines))
      (award (determine-award-level ratio))
    )
    (asserts! (is-none (map-get? repo-name-index { name: name })) err-already-registered)
    
    ;; Store repository data
    (map-set repositories
      { repo-id: repo-id }
      {
        owner: tx-sender,
        name: name,
        readme-lines: readme-lines,
        code-lines: code-lines,
        features-documented: u0,
        features-implemented: u0,
        last-readme-update: stacks-block-height,
        last-code-commit: stacks-block-height,
        disparity-ratio: ratio,
        award-level: award,
        registered-at: stacks-block-height
      }
    )
    
    ;; Index by name
    (map-set repo-name-index { name: name } { repo-id: repo-id })
    
    ;; Add to owner's list
    (add-repo-to-owner tx-sender repo-id)
    
    ;; Update global counters
    (var-set total-repos repo-id)
    (update-global-stats ratio)
    
    ;; Check if needs flagging
    (if (>= ratio danger-zone-ratio)
      (flag-repository repo-id ratio)
      true
    )
    
    (ok repo-id)
  )
)

;; Update README metrics
(define-public (update-readme (repo-id uint) (new-readme-lines uint) (features-documented uint))
  (let
    (
      (repo (unwrap! (map-get? repositories { repo-id: repo-id }) err-not-found))
      (old-lines (get readme-lines repo))
      (new-ratio (calculate-disparity-ratio new-readme-lines (get code-lines repo)))
      (new-award (determine-award-level new-ratio))
    )
    (asserts! (is-eq (get owner repo) tx-sender) err-owner-only)
    
    ;; Update repository
    (map-set repositories
      { repo-id: repo-id }
      (merge repo {
        readme-lines: new-readme-lines,
        features-documented: features-documented,
        last-readme-update: stacks-block-height,
        disparity-ratio: new-ratio,
        award-level: new-award
      })
    )
    
    ;; Record update in history
    (record-update repo-id (to-int (- new-readme-lines old-lines)) 0)
    
    ;; Update global stats
    (update-global-stats new-ratio)
    
    ;; Check for alerts
    (if (>= new-ratio danger-zone-ratio)
      (flag-repository repo-id new-ratio)
      true
    )
    
    (ok true)
  )
)

;; Update code implementation metrics
(define-public (update-code (repo-id uint) (new-code-lines uint) (features-implemented uint))
  (let
    (
      (repo (unwrap! (map-get? repositories { repo-id: repo-id }) err-not-found))
      (old-lines (get code-lines repo))
      (new-ratio (calculate-disparity-ratio (get readme-lines repo) new-code-lines))
      (new-award (determine-award-level new-ratio))
    )
    (asserts! (is-eq (get owner repo) tx-sender) err-owner-only)
    
    ;; Update repository
    (map-set repositories
      { repo-id: repo-id }
      (merge repo {
        code-lines: new-code-lines,
        features-implemented: features-implemented,
        last-code-commit: stacks-block-height,
        disparity-ratio: new-ratio,
        award-level: new-award
      })
    )
    
    ;; Record update in history
    (record-update repo-id 0 (to-int (- new-code-lines old-lines)))
    
    ;; Update global stats and potentially clear alert
    (update-global-stats new-ratio)
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get repository details
(define-read-only (get-repo (repo-id uint))
  (map-get? repositories { repo-id: repo-id })
)

;; Get repository by name
(define-read-only (get-repo-by-name (name (string-ascii 100)))
  (match (map-get? repo-name-index { name: name })
    entry (map-get? repositories { repo-id: (get repo-id entry) })
    none
  )
)

;; Get alert status
(define-read-only (get-alert (repo-id uint))
  (map-get? alerts { repo-id: repo-id })
)

;; Check if repository is in danger zone
(define-read-only (is-in-danger-zone (repo-id uint))
  (match (map-get? repositories { repo-id: repo-id })
    repo (>= (get disparity-ratio repo) danger-zone-ratio)
    false
  )
)

;; Get owner's repositories
(define-read-only (get-owner-repos (owner principal))
  (map-get? owner-repos { owner: owner })
)

;; Get global statistics
(define-read-only (get-statistics)
  {
    total-repos: (var-get total-repos),
    in-danger-zone: (var-get total-in-danger-zone),
    critical: (var-get total-critical),
    escaped: (var-get total-escaped)
  }
)

;; Calculate disparity for any readme/code ratio
(define-read-only (calculate-ratio (readme-lines uint) (code-lines uint))
  (calculate-disparity-ratio readme-lines code-lines)
)

;; Private Functions

;; Calculate the documentation-to-implementation ratio
(define-private (calculate-disparity-ratio (readme-lines uint) (code-lines uint))
  (if (is-eq code-lines u0)
    u999999 ;; Infinite disparity - README exists, no code
    (/ (* readme-lines u100) code-lines)
  )
)

;; Determine award level based on ratio
(define-private (determine-award-level (ratio uint))
  (if (>= ratio escape-velocity-ratio)
    award-gold
    (if (>= ratio critical-ratio)
      award-silver
      (if (>= ratio danger-zone-ratio)
        award-bronze
        award-none
      )
    )
  )
)

;; Flag repository with alert
(define-private (flag-repository (repo-id uint) (ratio uint))
  (let
    (
      (message (create-alert-message ratio))
      (level (determine-award-level ratio))
    )
    (map-set alerts
      { repo-id: repo-id }
      {
        is-flagged: true,
        alert-level: level,
        message: message,
        flagged-at: stacks-block-height
      }
    )
    true
  )
)

;; Create appropriate alert message
(define-private (create-alert-message (ratio uint))
  (if (>= ratio escape-velocity-ratio)
    "CRITICAL: Project has reached escape velocity - may never ship"
    (if (>= ratio critical-ratio)
      "WARNING: Severe README-to-code disparity detected"
      "NOTICE: Entering danger zone - more docs than code"
    )
  )
)

;; Update global statistics
(define-private (update-global-stats (ratio uint))
  (begin
    (if (>= ratio escape-velocity-ratio)
      (var-set total-escaped (+ (var-get total-escaped) u1))
      true
    )
    (if (>= ratio critical-ratio)
      (var-set total-critical (+ (var-get total-critical) u1))
      true
    )
    (if (>= ratio danger-zone-ratio)
      (var-set total-in-danger-zone (+ (var-get total-in-danger-zone) u1))
      true
    )
  )
)

;; Add repository to owner's list
(define-private (add-repo-to-owner (owner principal) (repo-id uint))
  (match (map-get? owner-repos { owner: owner })
    existing
      (map-set owner-repos
        { owner: owner }
        { repo-ids: (unwrap-panic (as-max-len? (append (get repo-ids existing) repo-id) u50)) }
      )
    (map-set owner-repos
      { owner: owner }
      { repo-ids: (list repo-id) }
    )
  )
)

;; Record update in history
(define-private (record-update (repo-id uint) (readme-delta int) (code-delta int))
  (let
    (
      (update-count (default-to u0 (get-update-count repo-id)))
    )
    (map-set update-history
      { repo-id: repo-id, update-count: (+ update-count u1) }
      {
        readme-lines-delta: readme-delta,
        code-lines-delta: code-delta,
        timestamp: stacks-block-height
      }
    )
  )
)

;; Get update count for a repo
(define-private (get-update-count (repo-id uint))
  (match (map-get? update-history { repo-id: repo-id, update-count: u0 })
    history (some u0)
    none
  )
)
