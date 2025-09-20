;; institution-authorization
;; Authorization system for educational institutions

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_ALREADY_EXISTS (err u201))
(define-constant ERR_NOT_FOUND (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_INSUFFICIENT_STAKE (err u204))
(define-constant ERR_PENDING_REVIEW (err u205))
(define-constant ERR_BLACKLISTED (err u206))

;; Contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MIN_STAKE_AMOUNT u1000000) ;; 1 STX in microSTX
(define-constant REVIEW_PERIOD u144) ;; ~24 hours in blocks
(define-constant MAX_INSTITUTIONS u1000)
(define-constant REPUTATION_THRESHOLD u50)

;; Data variables
(define-data-var total-institutions uint u0)
(define-data-var total-stake-pool uint u0)
(define-data-var governance-enabled bool true)
(define-data-var next-application-id uint u1)

;; Institution status constants
(define-constant STATUS_PENDING u1)
(define-constant STATUS_APPROVED u2)
(define-constant STATUS_SUSPENDED u3)
(define-constant STATUS_REVOKED u4)
(define-constant STATUS_BLACKLISTED u5)

;; Institution types
(define-constant TYPE_UNIVERSITY u1)
(define-constant TYPE_COLLEGE u2)
(define-constant TYPE_TRADE_SCHOOL u3)
(define-constant TYPE_CERTIFICATION_BODY u4)
(define-constant TYPE_GOVERNMENT_AGENCY u5)

;; Data structures
(define-map institutions
  { institution: principal }
  {
    institution-name: (string-ascii 128),
    institution-type: uint,
    registration-date: uint,
    status: uint,
    stake-amount: uint,
    reputation-score: uint,
    credentials-issued: uint,
    last-activity: uint,
    contact-info: (optional (string-ascii 256)),
    verification-documents: (optional (string-ascii 512)),
    website: (optional (string-ascii 128))
  }
)

(define-map institution-applications
  { application-id: uint }
  {
    applicant: principal,
    institution-name: (string-ascii 128),
    institution-type: uint,
    application-date: uint,
    review-deadline: uint,
    status: uint,
    stake-amount: uint,
    supporting-documents: (optional (string-ascii 512)),
    reviewer-notes: (optional (string-ascii 512))
  }
)

(define-map governance-votes
  { application-id: uint, voter: principal }
  { vote: bool, vote-date: uint, stake-weight: uint }
)

(define-map application-vote-summary
  { application-id: uint }
  { total-yes: uint, total-no: uint, total-voters: uint, vote-deadline: uint }
)

(define-map institution-reputation-history
  { institution: principal, block-height: uint }
  { reputation-score: uint, change-reason: (string-ascii 128), reporter: principal }
)

(define-map authorized-reviewers
  { reviewer: principal }
  { is-authorized: bool, authorization-date: uint, review-count: uint }
)

(define-map stake-holders
  { staker: principal }
  { total-staked: uint, institutions-supported: (list 20 principal) }
)

(define-map institution-metrics
  { institution: principal }
  {
    credentials-issued-monthly: uint,
    average-verification-time: uint,
    dispute-count: uint,
    satisfaction-rating: uint,
    last-audit-date: uint
  }
)

;; Private functions

(define-private (is-authorized-reviewer (reviewer principal))
  (default-to false 
    (get is-authorized 
      (map-get? authorized-reviewers { reviewer: reviewer })))
)

(define-private (increment-application-id)
  (let ((current-id (var-get next-application-id)))
    (var-set next-application-id (+ current-id u1))
    current-id
  )
)

(define-private (calculate-reputation-score (institution principal))
  (let (
    (current-data (unwrap-panic (map-get? institutions { institution: institution })))
    (credentials-issued (get credentials-issued current-data))
    (base-score u100)
  )
    (if (> credentials-issued u100)
      (+ base-score (/ credentials-issued u10))
      base-score
    )
  )
)

(define-private (is-valid-institution-type (institution-type uint))
  (or 
    (is-eq institution-type TYPE_UNIVERSITY)
    (is-eq institution-type TYPE_COLLEGE)
    (is-eq institution-type TYPE_TRADE_SCHOOL)
    (is-eq institution-type TYPE_CERTIFICATION_BODY)
    (is-eq institution-type TYPE_GOVERNMENT_AGENCY)
  )
)

(define-private (update-institution-activity (institution principal))
  (match (map-get? institutions { institution: institution })
    inst-data (begin
                (map-set institutions
                  { institution: institution }
                  (merge inst-data { last-activity: block-height }))
                true)
    false
  )
)

(define-private (process-stake (staker principal) (amount uint) (institution principal))
  (let (
    (current-stake (default-to { total-staked: u0, institutions-supported: (list) }
                     (map-get? stake-holders { staker: staker })))
    (updated-total (+ (get total-staked current-stake) amount))
    (updated-list (unwrap! (as-max-len?
                            (append (get institutions-supported current-stake) institution) u20)
                           false))
  )
    (map-set stake-holders
      { staker: staker }
      {
        total-staked: updated-total,
        institutions-supported: updated-list
      }
    )
    (var-set total-stake-pool (+ (var-get total-stake-pool) amount))
    true
  )
)

;; Read-only functions

(define-read-only (get-institution-info (institution principal))
  (map-get? institutions { institution: institution })
)

(define-read-only (get-application-info (application-id uint))
  (map-get? institution-applications { application-id: application-id })
)

(define-read-only (is-institution-authorized (institution principal))
  (match (map-get? institutions { institution: institution })
    inst-data (is-eq (get status inst-data) STATUS_APPROVED)
    false
  )
)

(define-read-only (get-institution-reputation (institution principal))
  (default-to u0 
    (get reputation-score 
      (map-get? institutions { institution: institution })))
)

(define-read-only (get-total-institutions)
  (var-get total-institutions)
)

(define-read-only (get-stake-pool-size)
  (var-get total-stake-pool)
)

(define-read-only (get-application-vote-summary (application-id uint))
  (map-get? application-vote-summary { application-id: application-id })
)

(define-read-only (has-user-voted (application-id uint) (voter principal))
  (is-some (map-get? governance-votes { application-id: application-id, voter: voter }))
)

(define-read-only (get-institution-metrics (institution principal))
  (map-get? institution-metrics { institution: institution })
)

(define-read-only (is-governance-enabled)
  (var-get governance-enabled)
)

(define-read-only (get-minimum-stake)
  MIN_STAKE_AMOUNT
)

;; Public functions

(define-public (add-authorized-reviewer (reviewer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-authorized-reviewer reviewer)) ERR_ALREADY_EXISTS)
    
    (map-set authorized-reviewers
      { reviewer: reviewer }
      {
        is-authorized: true,
        authorization-date: block-height,
        review-count: u0
      }
    )
    
    (ok true)
  )
)

(define-public (apply-for-authorization 
    (institution-name (string-ascii 128))
    (institution-type uint)
    (supporting-documents (optional (string-ascii 512)))
  )
  (let (
    (application-id (increment-application-id))
    (applicant tx-sender)
    (stake-amount (stx-get-balance applicant))
  )
    (asserts! (>= stake-amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
    (asserts! (is-valid-institution-type institution-type) ERR_INVALID_INPUT)
    (asserts! (is-none (map-get? institutions { institution: applicant })) ERR_ALREADY_EXISTS)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? MIN_STAKE_AMOUNT applicant (as-contract tx-sender)))
    
    ;; Create application record
    (map-set institution-applications
      { application-id: application-id }
      {
        applicant: applicant,
        institution-name: institution-name,
        institution-type: institution-type,
        application-date: block-height,
        review-deadline: (+ block-height REVIEW_PERIOD),
        status: STATUS_PENDING,
        stake-amount: MIN_STAKE_AMOUNT,
        supporting-documents: supporting-documents,
        reviewer-notes: none
      }
    )
    
    ;; Initialize vote summary
    (map-set application-vote-summary
      { application-id: application-id }
      {
        total-yes: u0,
        total-no: u0,
        total-voters: u0,
        vote-deadline: (+ block-height REVIEW_PERIOD)
      }
    )
    
    (ok application-id)
  )
)

(define-public (vote-on-application (application-id uint) (approve bool))
  (let (
    (voter tx-sender)
    (application (unwrap! (map-get? institution-applications { application-id: application-id }) ERR_NOT_FOUND))
    (vote-summary (unwrap! (map-get? application-vote-summary { application-id: application-id }) ERR_NOT_FOUND))
    (stake-weight (default-to u1 (get total-staked (map-get? stake-holders { staker: voter }))))
  )
    (asserts! (var-get governance-enabled) ERR_NOT_AUTHORIZED)
    (asserts! (is-authorized-reviewer voter) ERR_NOT_AUTHORIZED)
    (asserts! (< block-height (get vote-deadline vote-summary)) ERR_NOT_FOUND)
    (asserts! (not (has-user-voted application-id voter)) ERR_ALREADY_EXISTS)
    
    ;; Record vote
    (map-set governance-votes
      { application-id: application-id, voter: voter }
      {
        vote: approve,
        vote-date: block-height,
        stake-weight: stake-weight
      }
    )
    
    ;; Update vote summary
    (map-set application-vote-summary
      { application-id: application-id }
      {
        total-yes: (if approve (+ (get total-yes vote-summary) stake-weight) (get total-yes vote-summary)),
        total-no: (if approve (get total-no vote-summary) (+ (get total-no vote-summary) stake-weight)),
        total-voters: (+ (get total-voters vote-summary) u1),
        vote-deadline: (get vote-deadline vote-summary)
      }
    )
    
    (ok true)
  )
)

(define-public (approve-institution-application (application-id uint))
  (let (
    (application (unwrap! (map-get? institution-applications { application-id: application-id }) ERR_NOT_FOUND))
    (vote-summary (unwrap! (map-get? application-vote-summary { application-id: application-id }) ERR_NOT_FOUND))
    (applicant (get applicant application))
  )
    (asserts! (or 
                (is-eq tx-sender CONTRACT_OWNER)
                (is-authorized-reviewer tx-sender)
              ) ERR_NOT_AUTHORIZED)
    (asserts! (> (get total-yes vote-summary) (get total-no vote-summary)) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status application) STATUS_PENDING) ERR_INVALID_INPUT)
    
    ;; Create institution record
    (map-set institutions
      { institution: applicant }
      {
        institution-name: (get institution-name application),
        institution-type: (get institution-type application),
        registration-date: block-height,
        status: STATUS_APPROVED,
        stake-amount: (get stake-amount application),
        reputation-score: u100,
        credentials-issued: u0,
        last-activity: block-height,
        contact-info: none,
        verification-documents: (get supporting-documents application),
        website: none
      }
    )
    
    ;; Initialize metrics
    (map-set institution-metrics
      { institution: applicant }
      {
        credentials-issued-monthly: u0,
        average-verification-time: u0,
        dispute-count: u0,
        satisfaction-rating: u100,
        last-audit-date: block-height
      }
    )
    
    ;; Update application status
    (map-set institution-applications
      { application-id: application-id }
      (merge application { status: STATUS_APPROVED })
    )
    
    ;; Process stake
    (process-stake applicant (get stake-amount application) applicant)
    
    ;; Update total institutions count
    (var-set total-institutions (+ (var-get total-institutions) u1))
    
    (ok true)
  )
)

(define-public (update-institution-status (institution principal) (new-status uint))
  (let (
    (inst-data (unwrap! (map-get? institutions { institution: institution }) ERR_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (or 
                (is-eq new-status STATUS_APPROVED)
                (is-eq new-status STATUS_SUSPENDED)
                (is-eq new-status STATUS_REVOKED)
                (is-eq new-status STATUS_BLACKLISTED)
              ) ERR_INVALID_INPUT)
    
    (map-set institutions
      { institution: institution }
      (merge inst-data { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (update-reputation-score (institution principal) (new-score uint) (reason (string-ascii 128)))
  (let (
    (inst-data (unwrap! (map-get? institutions { institution: institution }) ERR_NOT_FOUND))
    (reporter tx-sender)
  )
    (asserts! (is-authorized-reviewer reporter) ERR_NOT_AUTHORIZED)
    (asserts! (<= new-score u200) ERR_INVALID_INPUT)
    
    ;; Update institution reputation
    (map-set institutions
      { institution: institution }
      (merge inst-data { reputation-score: new-score })
    )
    
    ;; Log reputation change
    (map-set institution-reputation-history
      { institution: institution, block-height: block-height }
      {
        reputation-score: new-score,
        change-reason: reason,
        reporter: reporter
      }
    )
    
    (ok true)
  )
)

(define-public (update-institution-metrics 
    (institution principal)
    (credentials-issued uint)
    (avg-verification-time uint)
    (satisfaction-rating uint)
  )
  (let (
    (inst-data (unwrap! (map-get? institutions { institution: institution }) ERR_NOT_FOUND))
  )
    (asserts! (or 
                (is-eq tx-sender institution)
                (is-eq tx-sender CONTRACT_OWNER)
              ) ERR_NOT_AUTHORIZED)
    
    ;; Update institution credentials count
    (map-set institutions
      { institution: institution }
      (merge inst-data { 
        credentials-issued: (+ (get credentials-issued inst-data) credentials-issued),
        last-activity: block-height
      })
    )
    
    ;; Update metrics
    (map-set institution-metrics
      { institution: institution }
      (merge 
        (default-to {
          credentials-issued-monthly: u0,
          average-verification-time: u0,
          dispute-count: u0,
          satisfaction-rating: u100,
          last-audit-date: block-height
        } (map-get? institution-metrics { institution: institution }))
        {
          credentials-issued-monthly: credentials-issued,
          average-verification-time: avg-verification-time,
          satisfaction-rating: satisfaction-rating
        }
      )
    )
    
    (ok true)
  )
)

(define-public (stake-for-institution (institution principal) (amount uint))
  (let (
    (staker tx-sender)
    (inst-data (unwrap! (map-get? institutions { institution: institution }) ERR_NOT_FOUND))
  )
    (asserts! (>= amount MIN_STAKE_AMOUNT) ERR_INSUFFICIENT_STAKE)
    (asserts! (is-eq (get status inst-data) STATUS_APPROVED) ERR_NOT_AUTHORIZED)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? amount staker (as-contract tx-sender)))
    
    ;; Process stake
    (process-stake staker amount institution)
    
    ;; Update institution stake
    (map-set institutions
      { institution: institution }
      (merge inst-data { 
        stake-amount: (+ (get stake-amount inst-data) amount)
      })
    )
    
    (ok true)
  )
)

(define-public (toggle-governance (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set governance-enabled enabled)
    (ok true)
  )
)
