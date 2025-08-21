;; Genomic Data Privacy Contract
;; Manages privacy-preserving genomic data storage and access control

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-DATA-NOT-FOUND (err u301))
(define-constant ERR-ACCESS-DENIED (err u302))
(define-constant ERR-INVALID-PERMISSION (err u303))
(define-constant ERR-ENCRYPTION-KEY-NOT-FOUND (err u304))

;; Data Variables
(define-data-var next-data-id uint u1)
(define-data-var next-access-log-id uint u1)

;; Data Maps
(define-map genomic-data-records
  { data-id: uint }
  {
    patient-id: principal,
    data-type: (string-ascii 50),
    encrypted-data-hash: (buff 32),
    encryption-key-id: uint,
    created-at: uint,
    last-accessed: uint,
    access-count: uint,
    retention-period: uint,
    anonymized: bool
  }
)

(define-map encryption-keys
  { key-id: uint }
  {
    patient-id: principal,
    key-hash: (buff 32),
    created-at: uint,
    rotated-at: (optional uint),
    active: bool,
    key-type: (string-ascii 20)
  }
)

(define-map data-access-permissions
  { data-id: uint, accessor: principal }
  {
    permission-type: (string-ascii 30),
    granted-at: uint,
    expires-at: (optional uint),
    granted-by: principal,
    purpose: (string-ascii 200),
    access-level: uint
  }
)

(define-map access-audit-log
  { log-id: uint }
  {
    data-id: uint,
    accessor: principal,
    access-type: (string-ascii 30),
    accessed-at: uint,
    ip-hash: (optional (buff 32)),
    purpose: (string-ascii 200),
    success: bool
  }
)

(define-map research-institutions
  { institution-id: principal }
  {
    name: (string-ascii 100),
    certification-level: uint,
    registered-at: uint,
    data-requests: uint,
    compliance-score: uint,
    active: bool
  }
)

;; Public Functions

;; Store encrypted genomic data
(define-public (store-genomic-data
  (data-type (string-ascii 50))
  (encrypted-data-hash (buff 32))
  (encryption-key-id uint)
  (retention-period uint)
  (anonymized bool))
  (let
    (
      (data-id (var-get next-data-id))
      (patient-id tx-sender)
    )
    ;; Verify encryption key belongs to patient
    (asserts!
      (is-eq patient-id
        (get patient-id
          (unwrap! (map-get? encryption-keys { key-id: encryption-key-id }) ERR-ENCRYPTION-KEY-NOT-FOUND)
        )
      )
      ERR-NOT-AUTHORIZED
    )

    (map-set genomic-data-records
      { data-id: data-id }
      {
        patient-id: patient-id,
        data-type: data-type,
        encrypted-data-hash: encrypted-data-hash,
        encryption-key-id: encryption-key-id,
        created-at: block-height,
        last-accessed: block-height,
        access-count: u0,
        retention-period: retention-period,
        anonymized: anonymized
      }
    )

    (var-set next-data-id (+ data-id u1))
    (ok data-id)
  )
)

;; Grant data access permission
(define-public (grant-data-access
  (data-id uint)
  (accessor principal)
  (permission-type (string-ascii 30))
  (expires-at (optional uint))
  (purpose (string-ascii 200))
  (access-level uint))
  (let
    (
      (data-record (unwrap! (map-get? genomic-data-records { data-id: data-id }) ERR-DATA-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get patient-id data-record)) ERR-NOT-AUTHORIZED)
    (asserts! (< access-level u4) ERR-INVALID-PERMISSION)

    (map-set data-access-permissions
      { data-id: data-id, accessor: accessor }
      {
        permission-type: permission-type,
        granted-at: block-height,
        expires-at: expires-at,
        granted-by: tx-sender,
        purpose: purpose,
        access-level: access-level
      }
    )

    (ok true)
  )
)

;; Access genomic data (with audit logging)
(define-public (access-genomic-data
  (data-id uint)
  (access-type (string-ascii 30))
  (purpose (string-ascii 200))
  (ip-hash (optional (buff 32))))
  (let
    (
      (data-record (unwrap! (map-get? genomic-data-records { data-id: data-id }) ERR-DATA-NOT-FOUND))
      (permission (map-get? data-access-permissions { data-id: data-id, accessor: tx-sender }))
      (log-id (var-get next-access-log-id))
      (has-permission (or
        (is-eq tx-sender (get patient-id data-record))
        (and
          (is-some permission)
          (match (get expires-at (unwrap-panic permission))
            expiry (< block-height expiry)
            true
          )
        )
      ))
    )

    ;; Log access attempt
    (map-set access-audit-log
      { log-id: log-id }
      {
        data-id: data-id,
        accessor: tx-sender,
        access-type: access-type,
        accessed-at: block-height,
        ip-hash: ip-hash,
        purpose: purpose,
        success: has-permission
      }
    )

    (var-set next-access-log-id (+ log-id u1))

    (if has-permission
      (begin
        ;; Update access statistics
        (map-set genomic-data-records
          { data-id: data-id }
          (merge data-record
            {
              last-accessed: block-height,
              access-count: (+ (get access-count data-record) u1)
            }
          )
        )
        (ok (get encrypted-data-hash data-record))
      )
      ERR-ACCESS-DENIED
    )
  )
)

;; Register research institution
(define-public (register-research-institution
  (institution-id principal)
  (name (string-ascii 100))
  (certification-level uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (< certification-level u6) ERR-INVALID-PERMISSION)

    (map-set research-institutions
      { institution-id: institution-id }
      {
        name: name,
        certification-level: certification-level,
        registered-at: block-height,
        data-requests: u0,
        compliance-score: u100,
        active: true
      }
    )

    (ok true)
  )
)

;; Create encryption key
(define-public (create-encryption-key
  (key-hash (buff 32))
  (key-type (string-ascii 20)))
  (let
    (
      (key-id (var-get next-data-id))
      (patient-id tx-sender)
    )
    (map-set encryption-keys
      { key-id: key-id }
      {
        patient-id: patient-id,
        key-hash: key-hash,
        created-at: block-height,
        rotated-at: none,
        active: true,
        key-type: key-type
      }
    )

    (ok key-id)
  )
)

;; Read-only Functions

;; Get data record (authorized access only)
(define-read-only (get-data-record (data-id uint))
  (let
    (
      (data-record (unwrap! (map-get? genomic-data-records { data-id: data-id }) ERR-DATA-NOT-FOUND))
    )
    (if (or
          (is-eq tx-sender (get patient-id data-record))
          (is-some (map-get? data-access-permissions { data-id: data-id, accessor: tx-sender })))
      (ok data-record)
      ERR-ACCESS-DENIED
    )
  )
)

;; Get access permissions for data
(define-read-only (get-access-permission (data-id uint) (accessor principal))
  (map-get? data-access-permissions { data-id: data-id, accessor: accessor })
)

;; Get access audit log entry
(define-read-only (get-access-log (log-id uint))
  (map-get? access-audit-log { log-id: log-id })
)

;; Check if institution is registered
(define-read-only (is-institution-registered (institution-id principal))
  (is-some (map-get? research-institutions { institution-id: institution-id }))
)

;; Get encryption key info (patient only)
(define-read-only (get-encryption-key (key-id uint))
  (let
    (
      (key-record (unwrap! (map-get? encryption-keys { key-id: key-id }) ERR-ENCRYPTION-KEY-NOT-FOUND))
    )
    (if (is-eq tx-sender (get patient-id key-record))
      (ok key-record)
      ERR-NOT-AUTHORIZED
    )
  )
)
