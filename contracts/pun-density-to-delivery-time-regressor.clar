;; title: pun-density-to-delivery-time-regressor
;; version: 1.0.0
;; summary: Predicts project delays based on pun density in project names
;; description: This contract calculates and tracks the correlation between
;;              wordplay creativity in project names and actual shipping delays.
;;              Each pun unit adds measurable delay to delivery timelines.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-pun-density (err u102))
(define-constant err-invalid-delay (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-not-shipped (err u105))
(define-constant err-invalid-status (err u106))

;; Base delay multiplier: weeks added per pun unit
(define-constant base-delay-multiplier u2)

;; Maximum pun density score (0-10 scale)
(define-constant max-pun-density u10)

;; Project status constants
(define-constant status-planning u1)
(define-constant status-in-progress u2)
(define-constant status-delayed u3)
(define-constant status-shipped u4)
(define-constant status-abandoned u5)

;; Data Variables
(define-data-var total-projects uint u0)
(define-data-var total-shipped-projects uint u0)
(define-data-var total-abandoned-projects uint u0)
(define-data-var cumulative-delay-weeks uint u0)

;; Data Maps

;; Maps project ID to project details
(define-map projects
  { project-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    pun-density: uint,
    predicted-delay-weeks: uint,
    actual-delay-weeks: uint,
    status: uint,
    registered-at: uint,
    shipped-at: (optional uint)
  }
)

;; Maps owner to their project IDs
(define-map owner-projects
  { owner: principal }
  { project-ids: (list 50 uint) }
)

;; Maps project names to project IDs (for lookups)
(define-map project-name-index
  { name: (string-ascii 100) }
  { project-id: uint }
)

;; Tracks historical accuracy of predictions
(define-map prediction-accuracy
  { project-id: uint }
  {
    predicted: uint,
    actual: uint,
    variance-percentage: uint
  }
)

;; Public Functions

;; Register a new project with pun density analysis
(define-public (register-project (name (string-ascii 100)) (pun-density uint) (baseline-weeks uint))
  (let
    (
      (project-id (+ (var-get total-projects) u1))
      (predicted-delay (calculate-predicted-delay pun-density baseline-weeks))
    )
    (asserts! (<= pun-density max-pun-density) err-invalid-pun-density)
    (asserts! (> baseline-weeks u0) err-invalid-delay)
    (asserts! (is-none (map-get? project-name-index { name: name })) err-already-exists)
    
    ;; Store project data
    (map-set projects
      { project-id: project-id }
      {
        owner: tx-sender,
        name: name,
        pun-density: pun-density,
        predicted-delay-weeks: predicted-delay,
        actual-delay-weeks: u0,
        status: status-planning,
        registered-at: stacks-block-height,
        shipped-at: none
      }
    )
    
    ;; Index by name
    (map-set project-name-index { name: name } { project-id: project-id })
    
    ;; Add to owner's project list
    (add-project-to-owner tx-sender project-id)
    
    ;; Update total projects counter
    (var-set total-projects project-id)
    
    (ok project-id)
  )
)

;; Update project status
(define-public (update-status (project-id uint) (new-status uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq (get owner project) tx-sender) err-owner-only)
    (asserts! (and (>= new-status status-planning) (<= new-status status-abandoned)) err-invalid-status)
    
    (map-set projects
      { project-id: project-id }
      (merge project { status: new-status })
    )
    
    ;; Update global counters if abandoned
    (if (is-eq new-status status-abandoned)
      (var-set total-abandoned-projects (+ (var-get total-abandoned-projects) u1))
      true
    )
    
    (ok true)
  )
)

;; Record actual ship date and calculate accuracy
(define-public (record-shipment (project-id uint) (actual-delay-weeks uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (predicted (get predicted-delay-weeks project))
      (variance (calculate-variance predicted actual-delay-weeks))
    )
    (asserts! (is-eq (get owner project) tx-sender) err-owner-only)
    
    ;; Update project with shipment data
    (map-set projects
      { project-id: project-id }
      (merge project {
        actual-delay-weeks: actual-delay-weeks,
        status: status-shipped,
        shipped-at: (some stacks-block-height)
      })
    )
    
    ;; Record prediction accuracy
    (map-set prediction-accuracy
      { project-id: project-id }
      {
        predicted: predicted,
        actual: actual-delay-weeks,
        variance-percentage: variance
      }
    )
    
    ;; Update global statistics
    (var-set total-shipped-projects (+ (var-get total-shipped-projects) u1))
    (var-set cumulative-delay-weeks (+ (var-get cumulative-delay-weeks) actual-delay-weeks))
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

;; Get project by name
(define-read-only (get-project-by-name (name (string-ascii 100)))
  (match (map-get? project-name-index { name: name })
    entry (map-get? projects { project-id: (get project-id entry) })
    none
  )
)

;; Get projects owned by an address
(define-read-only (get-owner-projects (owner principal))
  (map-get? owner-projects { owner: owner })
)

;; Get prediction accuracy for a project
(define-read-only (get-accuracy (project-id uint))
  (map-get? prediction-accuracy { project-id: project-id })
)

;; Get global statistics
(define-read-only (get-statistics)
  {
    total-projects: (var-get total-projects),
    total-shipped: (var-get total-shipped-projects),
    total-abandoned: (var-get total-abandoned-projects),
    cumulative-delay-weeks: (var-get cumulative-delay-weeks),
    average-delay: (if (> (var-get total-shipped-projects) u0)
      (/ (var-get cumulative-delay-weeks) (var-get total-shipped-projects))
      u0
    )
  }
)

;; Calculate predicted delay for given pun density
(define-read-only (calculate-delay-prediction (pun-density uint) (baseline-weeks uint))
  (calculate-predicted-delay pun-density baseline-weeks)
)

;; Private Functions

;; Calculate predicted delay based on pun density
(define-private (calculate-predicted-delay (pun-density uint) (baseline-weeks uint))
  (let
    (
      (delay-factor (* pun-density base-delay-multiplier))
      (exponential-factor (if (> pun-density u7) (* (- pun-density u7) u3) u0))
    )
    (+ baseline-weeks delay-factor exponential-factor)
  )
)

;; Calculate variance between predicted and actual
(define-private (calculate-variance (predicted uint) (actual uint))
  (let
    (
      (difference (if (> predicted actual)
        (- predicted actual)
        (- actual predicted)
      ))
    )
    (if (> predicted u0)
      (/ (* difference u100) predicted)
      u0
    )
  )
)

;; Add project to owner's list
(define-private (add-project-to-owner (owner principal) (project-id uint))
  (match (map-get? owner-projects { owner: owner })
    existing-entry
      (map-set owner-projects
        { owner: owner }
        { project-ids: (unwrap-panic (as-max-len? (append (get project-ids existing-entry) project-id) u50)) }
      )
    (map-set owner-projects
      { owner: owner }
      { project-ids: (list project-id) }
    )
  )
)
