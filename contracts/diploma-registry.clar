;; diploma-registry
;; Immutable registry for educational certificates and diplomas

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ALREADY_EXISTS (err u101))
(define-constant ERR_NOT_FOUND (err u102))
(define-constant ERR_INVALID_INPUT (err u103))
(define-constant ERR_EXPIRED (err u104))
(define-constant ERR_ACCESS_DENIED (err u105))

;; Contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MAX_CREDENTIAL_TYPES u50)
(define-constant MAX_STRING_LENGTH u256)

;; Data variables
(define-data-var next-credential-id uint u1)
(define-data-var total-credentials uint u0)
(define-data-var registry-status bool true)

;; Credential status constants
(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_SUSPENDED u2)
(define-constant STATUS_REVOKED u3)
(define-constant STATUS_EXPIRED u4)

;; Data structures
(define-map credentials
  { credential-id: uint }
  {
    student-principal: principal,
    institution-principal: principal,
    credential-type: (string-ascii 64),
    credential-title: (string-ascii 128),
    issue-date: uint,
    expiration-date: (optional uint),
    grade: (optional (string-ascii 32)),
    field-of-study: (string-ascii 128),
    institution-name: (string-ascii 128),
    credential-hash: (buff 32),
    status: uint,
    metadata: (optional (string-ascii 256))
  }
)

(define-map student-credentials
  { student: principal }
  { credential-ids: (list 50 uint) }
)

(define-map institution-issued
  { institution: principal }
  { issued-count: uint, credential-ids: (list 100 uint) }
)

(define-map credential-verification-logs
  { credential-id: uint, verifier: principal }
  { verification-date: uint, verification-count: uint }
)

(define-map public-credentials
  { credential-id: uint }
  { is-public: bool, view-count: uint }
)

(define-map credential-types
  { type-name: (string-ascii 64) }
  { is-active: bool, total-issued: uint, description: (string-ascii 256) }
)

;; Authorization map for institutions
(define-map authorized-institutions
  { institution: principal }
  { 
    is-authorized: bool, 
    authorized-date: uint,
    institution-name: (string-ascii 128),
    reputation-score: uint
  }
)

;; Private functions

(define-private (is-authorized-institution (institution principal))
  (default-to false (get is-authorized (map-get? authorized-institutions { institution: institution })))
)

(define-private (increment-credential-id)
  (let ((current-id (var-get next-credential-id)))
    (var-set next-credential-id (+ current-id u1))
    current-id
  )
)

(define-private (add-credential-to-student (student principal) (credential-id uint))
  (let (
    (current-creds (default-to { credential-ids: (list) } 
                   (map-get? student-credentials { student: student })))
    (updated-list (unwrap! (as-max-len? 
                           (append (get credential-ids current-creds) credential-id) u50)
                           false))
  )
    (map-set student-credentials 
      { student: student }
      { credential-ids: updated-list })
    true
  )
)

(define-private (add-credential-to-institution (institution principal) (credential-id uint))
  (let (
    (current-data (default-to { issued-count: u0, credential-ids: (list) } 
                   (map-get? institution-issued { institution: institution })))
    (updated-count (+ (get issued-count current-data) u1))
    (updated-list (unwrap! (as-max-len? 
                           (append (get credential-ids current-data) credential-id) u100)
                           false))
  )
    (map-set institution-issued 
      { institution: institution }
      { issued-count: updated-count, credential-ids: updated-list })
    true
  )
)

(define-private (is-credential-owner-or-public (credential-id uint) (requester principal))
  (match (map-get? credentials { credential-id: credential-id })
    credential (or 
                 (is-eq (get student-principal credential) requester)
                 (is-eq (get institution-principal credential) requester)
                 (default-to false 
                   (get is-public (map-get? public-credentials { credential-id: credential-id }))))
    false
  )
)

(define-private (validate-dates (issue-date uint) (expiration-date (optional uint)))
  (match expiration-date
    exp-date (and (> issue-date u0) (> exp-date issue-date))
    (> issue-date u0)
  )
)

;; Read-only functions

(define-read-only (get-credential (credential-id uint))
  (map-get? credentials { credential-id: credential-id })
)

(define-read-only (get-student-credentials (student principal))
  (get credential-ids (default-to { credential-ids: (list) } 
    (map-get? student-credentials { student: student })))
)

(define-read-only (get-institution-stats (institution principal))
  (map-get? institution-issued { institution: institution })
)

(define-read-only (get-total-credentials)
  (var-get total-credentials)
)

(define-read-only (is-credential-valid (credential-id uint))
  (match (map-get? credentials { credential-id: credential-id })
    credential (let (
      (status (get status credential))
      (exp-date (get expiration-date credential))
    )
      (and 
        (is-eq status STATUS_ACTIVE)
        (match exp-date
          expiry (< block-height expiry)
          true
        )
      )
    )
    false
  )
)

(define-read-only (get-verification-count (credential-id uint))
  (fold + 
    (map get-verification-for-credential (list tx-sender))
    u0
  )
)

(define-read-only (get-verification-for-credential (verifier principal))
  (default-to u0 
    (get verification-count 
      (map-get? credential-verification-logs 
        { credential-id: u0, verifier: verifier })))
)

(define-read-only (get-credential-type-stats (type-name (string-ascii 64)))
  (map-get? credential-types { type-name: type-name })
)

(define-read-only (is-registry-active)
  (var-get registry-status)
)

;; Public functions

(define-public (authorize-institution (institution principal) (institution-name (string-ascii 128)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (not (is-authorized-institution institution)) ERR_ALREADY_EXISTS)
    (map-set authorized-institutions
      { institution: institution }
      {
        is-authorized: true,
        authorized-date: block-height,
        institution-name: institution-name,
        reputation-score: u100
      }
    )
    (ok true)
  )
)

(define-public (issue-credential 
    (student principal)
    (credential-type (string-ascii 64))
    (credential-title (string-ascii 128))
    (field-of-study (string-ascii 128))
    (institution-name (string-ascii 128))
    (grade (optional (string-ascii 32)))
    (expiration-date (optional uint))
    (credential-hash (buff 32))
    (metadata (optional (string-ascii 256)))
  )
  (let (
    (credential-id (increment-credential-id))
    (issue-date block-height)
    (issuing-institution tx-sender)
  )
    (asserts! (var-get registry-status) ERR_ACCESS_DENIED)
    (asserts! (is-authorized-institution issuing-institution) ERR_NOT_AUTHORIZED)
    (asserts! (validate-dates issue-date expiration-date) ERR_INVALID_INPUT)
    
    ;; Create the credential record
    (map-set credentials
      { credential-id: credential-id }
      {
        student-principal: student,
        institution-principal: issuing-institution,
        credential-type: credential-type,
        credential-title: credential-title,
        issue-date: issue-date,
        expiration-date: expiration-date,
        grade: grade,
        field-of-study: field-of-study,
        institution-name: institution-name,
        credential-hash: credential-hash,
        status: STATUS_ACTIVE,
        metadata: metadata
      }
    )
    
    ;; Update student and institution records
    (add-credential-to-student student credential-id)
    (add-credential-to-institution issuing-institution credential-id)
    
    ;; Update total credentials count
    (var-set total-credentials (+ (var-get total-credentials) u1))
    
    ;; Initialize credential type if it doesn't exist
    (map-set credential-types
      { type-name: credential-type }
      {
        is-active: true,
        total-issued: (+ (default-to u0 
                           (get total-issued 
                             (map-get? credential-types { type-name: credential-type }))) u1),
        description: credential-type
      }
    )
    
    (ok credential-id)
  )
)

(define-public (verify-credential (credential-id uint))
  (let (
    (credential (unwrap! (map-get? credentials { credential-id: credential-id }) ERR_NOT_FOUND))
    (verifier tx-sender)
  )
    (asserts! (or 
                (is-credential-owner-or-public credential-id verifier)
                (is-authorized-institution verifier)
              ) ERR_ACCESS_DENIED)
    
    ;; Log the verification
    (map-set credential-verification-logs
      { credential-id: credential-id, verifier: verifier }
      {
        verification-date: block-height,
        verification-count: (+ (default-to u0 
                                 (get verification-count 
                                   (map-get? credential-verification-logs 
                                     { credential-id: credential-id, verifier: verifier }))) u1)
      }
    )
    
    ;; Update view count if public
    (match (map-get? public-credentials { credential-id: credential-id })
      public-data (map-set public-credentials
                    { credential-id: credential-id }
                    {
                      is-public: (get is-public public-data),
                      view-count: (+ (get view-count public-data) u1)
                    })
      true
    )
    
    (ok {
      valid: (is-credential-valid credential-id),
      credential: credential
    })
  )
)

(define-public (update-credential-status (credential-id uint) (new-status uint))
  (let (
    (credential (unwrap! (map-get? credentials { credential-id: credential-id }) ERR_NOT_FOUND))
    (requester tx-sender)
  )
    (asserts! (or 
                (is-eq requester (get institution-principal credential))
                (is-eq requester CONTRACT_OWNER)
              ) ERR_NOT_AUTHORIZED)
    
    (asserts! (or 
                (is-eq new-status STATUS_ACTIVE)
                (is-eq new-status STATUS_SUSPENDED)
                (is-eq new-status STATUS_REVOKED)
                (is-eq new-status STATUS_EXPIRED)
              ) ERR_INVALID_INPUT)
    
    (map-set credentials
      { credential-id: credential-id }
      (merge credential { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (set-credential-visibility (credential-id uint) (is-public bool))
  (let (
    (credential (unwrap! (map-get? credentials { credential-id: credential-id }) ERR_NOT_FOUND))
    (student (get student-principal credential))
  )
    (asserts! (is-eq tx-sender student) ERR_NOT_AUTHORIZED)
    
    (map-set public-credentials
      { credential-id: credential-id }
      {
        is-public: is-public,
        view-count: (default-to u0 
                      (get view-count 
                        (map-get? public-credentials { credential-id: credential-id })))
      }
    )
    
    (ok true)
  )
)

(define-public (revoke-institution-authorization (institution principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (asserts! (is-authorized-institution institution) ERR_NOT_FOUND)
    
    (map-set authorized-institutions
      { institution: institution }
      (merge 
        (unwrap-panic (map-get? authorized-institutions { institution: institution }))
        { is-authorized: false }
      )
    )
    
    (ok true)
  )
)

(define-public (update-registry-status (active bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (var-set registry-status active)
    (ok true)
  )
)
