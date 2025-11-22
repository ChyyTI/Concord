;; Concord - Bitcoin-Secured Collective Decision Protocol on Stacks
;; A smart contract for decentralized community governance with initiative voting and shared fund management

;; Constants
(define-constant CONCORD-ADMIN tx-sender)
(define-constant DECISION-TIMEFRAME u1008) ;; ~7 days in blocks
(define-constant MIN-PARTICIPANT-STAKE u1000000) ;; Minimum tokens to create initiative
(define-constant ERR-PERMISSION-DENIED (err u100))
(define-constant ERR-INVALID-INITIATIVE (err u101))
(define-constant ERR-DECISION-FINALIZED (err u102))
(define-constant ERR-PARTICIPANT-ALREADY-ENGAGED (err u103))
(define-constant ERR-INADEQUATE-PARTICIPATION-LEVEL (err u104))
(define-constant ERR-INVALID-INITIATIVE-CLASS (err u105))

;; Data Maps
(define-map collective-initiatives
  { initiative-id: uint }
  {
    proposer: principal,
    initiative-name: (string-ascii 256),
    initiative-description: (string-ascii 1024),
    supporting-engagement: uint,
    opposing-engagement: uint,
    proposal-block: uint,
    deadline-block: uint,
    status: (string-ascii 16),
    initiative-class: (string-ascii 32),
    supplementary-metadata: (optional (buff 256))
  }
)

(define-map engagement-records
  { initiative-id: uint, participant: principal }
  { participant-stance: (string-ascii 8), participant-engagement-level: uint }
)

(define-map participant-stakes
  { participant: principal }
  { commitment-amount: uint, commitment-start-block: uint }
)

(define-map shared-resources
  { account: principal }
  { pooled-funds: uint }
)

;; Data Variables
(define-data-var initiative-tracker uint u0)
(define-data-var total-participant-commitment uint u0)

;; Get next initiative ID
(define-private (get-next-initiative-id)
  (let ((tracker (var-get initiative-tracker)))
    (var-set initiative-tracker (+ tracker u1))
    tracker
  )
)

;; Create a new collective initiative
(define-public (create-initiative (name (string-ascii 256)) (description (string-ascii 1024)) (class (string-ascii 32)))
  (let (
    (proposer-commitment (default-to u0 (get commitment-amount (map-get? participant-stakes { participant: tx-sender }))))
    (init-id (get-next-initiative-id))
    (deadline (+ burn-block-height DECISION-TIMEFRAME))
  )
    (asserts! (>= proposer-commitment MIN-PARTICIPANT-STAKE) ERR-INADEQUATE-PARTICIPATION-LEVEL)
    (asserts! (or (is-eq class "resource-distribution") (is-eq class "operational-decision") (is-eq class "infrastructure-upgrade")) ERR-INVALID-INITIATIVE-CLASS)
    (map-insert collective-initiatives
      { initiative-id: init-id }
      {
        proposer: tx-sender,
        initiative-name: name,
        initiative-description: description,
        supporting-engagement: u0,
        opposing-engagement: u0,
        proposal-block: burn-block-height,
        deadline-block: deadline,
        status: "open",
        initiative-class: class,
        supplementary-metadata: none
      }
    )
    (ok init-id)
  )
)

;; Commit tokens to participate in governance
(define-public (commit-participation-stake (amount uint))
  (let ((existing-commitment (default-to u0 (get commitment-amount (map-get? participant-stakes { participant: tx-sender })))))
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set participant-stakes
      { participant: tx-sender }
      { commitment-amount: (+ existing-commitment amount), commitment-start-block: burn-block-height }
    )
    (var-set total-participant-commitment (+ (var-get total-participant-commitment) amount))
    (ok true)
  )
)

;; Engage in collective decision-making
(define-public (engage-in-initiative (initiative-id uint) (stance (string-ascii 8)))
  (let (
    (initiative (unwrap! (map-get? collective-initiatives { initiative-id: initiative-id }) ERR-INVALID-INITIATIVE))
    (participant-engagement (default-to u0 (get commitment-amount (map-get? participant-stakes { participant: tx-sender }))))
    (prior-engagement-record (map-get? engagement-records { initiative-id: initiative-id, participant: tx-sender }))
  )
    (asserts! (is-eq (get status initiative) "open") ERR-DECISION-FINALIZED)
    (asserts! (< burn-block-height (get deadline-block initiative)) ERR-DECISION-FINALIZED)
    (asserts! (is-none prior-engagement-record) ERR-PARTICIPANT-ALREADY-ENGAGED)
    (asserts! (> participant-engagement u0) ERR-INADEQUATE-PARTICIPATION-LEVEL)
    (asserts! (or (is-eq stance "support") (is-eq stance "oppose")) ERR-INVALID-INITIATIVE)
    
    (if (is-eq stance "support")
      (map-set collective-initiatives
        { initiative-id: initiative-id }
        (merge initiative { supporting-engagement: (+ (get supporting-engagement initiative) participant-engagement) })
      )
      (map-set collective-initiatives
        { initiative-id: initiative-id }
        (merge initiative { opposing-engagement: (+ (get opposing-engagement initiative) participant-engagement) })
      )
    )
    
    (map-insert engagement-records
      { initiative-id: initiative-id, participant: tx-sender }
      { participant-stance: stance, participant-engagement-level: participant-engagement }
    )
    (ok true)
  )
)

;; Resolve collective decision and determine initiative outcome
(define-public (resolve-collective-decision (initiative-id uint))
  (let ((initiative (unwrap! (map-get? collective-initiatives { initiative-id: initiative-id }) ERR-INVALID-INITIATIVE)))
    (asserts! (>= burn-block-height (get deadline-block initiative)) ERR-DECISION-FINALIZED)
    (asserts! (is-eq (get status initiative) "open") ERR-INVALID-INITIATIVE)
    
    (if (> (get supporting-engagement initiative) (get opposing-engagement initiative))
      (map-set collective-initiatives
        { initiative-id: initiative-id }
        (merge initiative { status: "adopted" })
      )
      (map-set collective-initiatives
        { initiative-id: initiative-id }
        (merge initiative { status: "declined" })
      )
    )
    (ok true)
  )
)

;; Reduce participation commitment
(define-public (reduce-participation-stake (amount uint))
  (let ((current-commitment (unwrap! (map-get? participant-stakes { participant: tx-sender }) ERR-INADEQUATE-PARTICIPATION-LEVEL)))
    (asserts! (>= (get commitment-amount current-commitment) amount) ERR-INADEQUATE-PARTICIPATION-LEVEL)
    (try! (stx-transfer? amount (as-contract tx-sender) tx-sender))
    (map-set participant-stakes
      { participant: tx-sender }
      { commitment-amount: (- (get commitment-amount current-commitment) amount), commitment-start-block: (get commitment-start-block current-commitment) }
    )
    (var-set total-participant-commitment (- (var-get total-participant-commitment) amount))
    (ok true)
  )
)

;; Read-only functions
(define-read-only (inspect-initiative (initiative-id uint))
  (map-get? collective-initiatives { initiative-id: initiative-id })
)

(define-read-only (inspect-engagement-record (initiative-id uint) (participant principal))
  (map-get? engagement-records { initiative-id: initiative-id, participant: participant })
)

(define-read-only (inspect-participant-commitment (participant principal))
  (map-get? participant-stakes { participant: participant })
)

(define-read-only (inspect-total-commitment)
  (var-get total-participant-commitment)
)

(define-read-only (inspect-initiative-count)
  (var-get initiative-tracker)
)