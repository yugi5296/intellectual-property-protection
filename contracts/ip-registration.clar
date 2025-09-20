;; IP Registration Contract
;; Register patents, trademarks, and copyrights with timestamps

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_IP_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_TYPE (err u103))
(define-constant ERR_INVALID_OWNER (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))
(define-constant ERR_EXPIRED (err u106))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u107))
(define-constant ERR_INVALID_STATUS (err u108))

;; IP Types
(define-constant IP_TYPE_PATENT "patent")
(define-constant IP_TYPE_TRADEMARK "trademark")
(define-constant IP_TYPE_COPYRIGHT "copyright")
(define-constant IP_TYPE_TRADE_SECRET "trade-secret")

;; Data Variables
(define-data-var next-ip-id uint u1)
(define-data-var total-registered-ips uint u0)
(define-data-var registration-fee uint u1000000) ;; 1 STX in micro-STX
(define-data-var renewal-fee uint u500000) ;; 0.5 STX in micro-STX
(define-data-var registration-open bool true)

;; Data Maps
(define-map intellectual-property
    { ip-id: uint }
    {
        title: (string-ascii 200),
        description: (string-ascii 1000),
        ip-type: (string-ascii 20),
        owner: principal,
        creator: principal,
        registration-block: uint,
        expiry-block: uint,
        status: (string-ascii 20),
        document-hash: (buff 32),
        priority-date: uint,
        jurisdiction: (string-ascii 50)
    }
)

(define-map ip-documents
    { ip-id: uint }
    {
        primary-document: (string-ascii 200),
        supporting-documents: (list 10 (string-ascii 200)),
        document-hashes: (list 10 (buff 32)),
        upload-timestamp: uint
    }
)

(define-map ip-ownership-history
    { ip-id: uint, transfer-id: uint }
    {
        previous-owner: principal,
        new-owner: principal,
        transfer-date: uint,
        transfer-reason: (string-ascii 100),
        transfer-fee: uint
    }
)

(define-map owner-ips
    { owner: principal }
    {
        ip-list: (list 50 uint),
        total-owned: uint,
        total-created: uint
    }
)

(define-map ip-renewals
    { ip-id: uint, renewal-id: uint }
    {
        renewal-date: uint,
        new-expiry: uint,
        renewal-fee-paid: uint,
        renewed-by: principal
    }
)

(define-map ip-statistics
    { ip-type: (string-ascii 20) }
    {
        total-registered: uint,
        active-count: uint,
        expired-count: uint,
        transferred-count: uint
    }
)

;; Admin Functions
(define-public (set-registration-fee (fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set registration-fee fee)
        (ok fee)
    )
)

(define-public (set-renewal-fee (fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set renewal-fee fee)
        (ok fee)
    )
)

(define-public (set-registration-status (status bool))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set registration-open status)
        (ok status)
    )
)

;; Core Registration Functions
(define-public (register-ip (title (string-ascii 200)) (description (string-ascii 1000)) (ip-type (string-ascii 20)) (document-hash (buff 32)) (jurisdiction (string-ascii 50)) (duration-blocks uint))
    (let
        (
            (ip-id (var-get next-ip-id))
            (registration-block stacks-block-height)
            (expiry-block (+ stacks-block-height duration-blocks))
            (current-fee (var-get registration-fee))
        )
        (asserts! (var-get registration-open) ERR_INVALID_STATUS)
        (asserts! (is-valid-ip-type ip-type) ERR_INVALID_TYPE)
        (asserts! (> duration-blocks u0) ERR_INVALID_STATUS)
        
        ;; Check payment (in a real implementation, this would involve STX transfer)
        ;; For now, we'll skip payment validation
        
        ;; Register the IP
        (map-set intellectual-property
            { ip-id: ip-id }
            {
                title: title,
                description: description,
                ip-type: ip-type,
                owner: tx-sender,
                creator: tx-sender,
                registration-block: registration-block,
                expiry-block: expiry-block,
                status: "active",
                document-hash: document-hash,
                priority-date: registration-block,
                jurisdiction: jurisdiction
            }
        )
        
        ;; Update counters
        (var-set next-ip-id (+ ip-id u1))
        (var-set total-registered-ips (+ (var-get total-registered-ips) u1))
        
        ;; Update owner tracking
        (update-owner-ips tx-sender ip-id "register")
        
        ;; Update statistics
        (update-ip-statistics ip-type "register")
        
        (ok ip-id)
    )
)

(define-public (transfer-ip (ip-id uint) (new-owner principal) (transfer-reason (string-ascii 100)))
    (let
        (
            (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) ERR_IP_NOT_FOUND))
            (current-owner (get owner ip-data))
            (transfer-id (get-next-transfer-id ip-id))
        )
        (asserts! (is-eq tx-sender current-owner) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status ip-data) "active") ERR_INVALID_STATUS)
        (asserts! (not (is-eq current-owner new-owner)) ERR_INVALID_OWNER)
        
        ;; Update IP ownership
        (map-set intellectual-property
            { ip-id: ip-id }
            (merge ip-data { owner: new-owner })
        )
        
        ;; Record transfer history
        (map-set ip-ownership-history
            { ip-id: ip-id, transfer-id: transfer-id }
            {
                previous-owner: current-owner,
                new-owner: new-owner,
                transfer-date: stacks-block-height,
                transfer-reason: transfer-reason,
                transfer-fee: u0
            }
        )
        
        ;; Update owner tracking
        (update-owner-ips current-owner ip-id "transfer-out")
        (update-owner-ips new-owner ip-id "transfer-in")
        
        ;; Update statistics
        (update-ip-statistics (get ip-type ip-data) "transfer")
        
        (ok true)
    )
)

(define-public (renew-ip (ip-id uint) (additional-blocks uint))
    (let
        (
            (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) ERR_IP_NOT_FOUND))
            (current-owner (get owner ip-data))
            (current-expiry (get expiry-block ip-data))
            (new-expiry (+ current-expiry additional-blocks))
            (renewal-id (get-next-renewal-id ip-id))
        )
        (asserts! (is-eq tx-sender current-owner) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status ip-data) "active") ERR_INVALID_STATUS)
        (asserts! (> additional-blocks u0) ERR_INVALID_STATUS)
        
        ;; Update expiry date
        (map-set intellectual-property
            { ip-id: ip-id }
            (merge ip-data { expiry-block: new-expiry })
        )
        
        ;; Record renewal
        (map-set ip-renewals
            { ip-id: ip-id, renewal-id: renewal-id }
            {
                renewal-date: stacks-block-height,
                new-expiry: new-expiry,
                renewal-fee-paid: (var-get renewal-fee),
                renewed-by: tx-sender
            }
        )
        
        (ok new-expiry)
    )
)

(define-public (update-ip-status (ip-id uint) (new-status (string-ascii 20)))
    (let
        (
            (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) ERR_IP_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
        
        ;; Update status
        (map-set intellectual-property
            { ip-id: ip-id }
            (merge ip-data { status: new-status })
        )
        
        ;; Update statistics if expired
        (if (is-eq new-status "expired")
            (update-ip-statistics (get ip-type ip-data) "expire")
            true
        )
        
        (ok new-status)
    )
)

(define-public (add-ip-documents (ip-id uint) (primary-document (string-ascii 200)) (supporting-docs (list 10 (string-ascii 200))) (doc-hashes (list 10 (buff 32))))
    (let
        (
            (ip-data (unwrap! (map-get? intellectual-property { ip-id: ip-id }) ERR_IP_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get owner ip-data)) ERR_UNAUTHORIZED)
        
        (map-set ip-documents
            { ip-id: ip-id }
            {
                primary-document: primary-document,
                supporting-documents: supporting-docs,
                document-hashes: doc-hashes,
                upload-timestamp: stacks-block-height
            }
        )
        
        (ok true)
    )
)

;; Helper Functions
(define-private (is-valid-ip-type (ip-type (string-ascii 20)))
    (or
        (is-eq ip-type IP_TYPE_PATENT)
        (is-eq ip-type IP_TYPE_TRADEMARK)
        (is-eq ip-type IP_TYPE_COPYRIGHT)
        (is-eq ip-type IP_TYPE_TRADE_SECRET)
    )
)

(define-private (is-valid-status (status (string-ascii 20)))
    (or
        (is-eq status "active")
        (is-eq status "expired")
        (is-eq status "revoked")
        (is-eq status "pending")
        (is-eq status "suspended")
    )
)

(define-private (get-next-transfer-id (ip-id uint))
    ;; Simple implementation - in production, this would be more sophisticated
    u1
)

(define-private (get-next-renewal-id (ip-id uint))
    ;; Simple implementation - in production, this would be more sophisticated
    u1
)

(define-private (update-owner-ips (owner principal) (ip-id uint) (action (string-ascii 20)))
    (let
        (
            (current-data (default-to
                { ip-list: (list), total-owned: u0, total-created: u0 }
                (map-get? owner-ips { owner: owner })
            ))
        )
        (if (is-eq action "register")
            (let
                (
                    (updated-list (unwrap! (as-max-len? (append (get ip-list current-data) ip-id) u50) false))
                )
                (map-set owner-ips
                    { owner: owner }
                    {
                        ip-list: updated-list,
                        total-owned: (+ (get total-owned current-data) u1),
                        total-created: (+ (get total-created current-data) u1)
                    }
                )
                true
            )
            (if (is-eq action "transfer-in")
                (let
                    (
                        (updated-list (unwrap! (as-max-len? (append (get ip-list current-data) ip-id) u50) false))
                    )
                    (map-set owner-ips
                        { owner: owner }
                        {
                            ip-list: updated-list,
                            total-owned: (+ (get total-owned current-data) u1),
                            total-created: (get total-created current-data)
                        }
                    )
                    true
                )
                (if (is-eq action "transfer-out")
                    (map-set owner-ips
                        { owner: owner }
                        (merge current-data { total-owned: (- (get total-owned current-data) u1) })
                    )
                    true
                )
            )
        )
    )
)

(define-private (update-ip-statistics (ip-type (string-ascii 20)) (action (string-ascii 20)))
    (let
        (
            (current-stats (default-to
                { total-registered: u0, active-count: u0, expired-count: u0, transferred-count: u0 }
                (map-get? ip-statistics { ip-type: ip-type })
            ))
        )
        (if (is-eq action "register")
            (map-set ip-statistics
                { ip-type: ip-type }
                (merge current-stats {
                    total-registered: (+ (get total-registered current-stats) u1),
                    active-count: (+ (get active-count current-stats) u1)
                })
            )
            (if (is-eq action "transfer")
                (map-set ip-statistics
                    { ip-type: ip-type }
                    (merge current-stats {
                        transferred-count: (+ (get transferred-count current-stats) u1)
                    })
                )
                (if (is-eq action "expire")
                    (map-set ip-statistics
                        { ip-type: ip-type }
                        (merge current-stats {
                            active-count: (- (get active-count current-stats) u1),
                            expired-count: (+ (get expired-count current-stats) u1)
                        })
                    )
                    true
                )
            )
        )
        true
    )
)

;; Read-only Functions
(define-read-only (get-ip-details (ip-id uint))
    (map-get? intellectual-property { ip-id: ip-id })
)

(define-read-only (get-ip-documents (ip-id uint))
    (map-get? ip-documents { ip-id: ip-id })
)

(define-read-only (get-ip-ownership-history (ip-id uint) (transfer-id uint))
    (map-get? ip-ownership-history { ip-id: ip-id, transfer-id: transfer-id })
)

(define-read-only (get-owner-ips (owner principal))
    (map-get? owner-ips { owner: owner })
)

(define-read-only (get-ip-renewals (ip-id uint) (renewal-id uint))
    (map-get? ip-renewals { ip-id: ip-id, renewal-id: renewal-id })
)

(define-read-only (get-ip-statistics (ip-type (string-ascii 20)))
    (map-get? ip-statistics { ip-type: ip-type })
)

(define-read-only (verify-ownership (ip-id uint) (owner principal))
    (match (map-get? intellectual-property { ip-id: ip-id })
        ip-data (is-eq (get owner ip-data) owner)
        false
    )
)

(define-read-only (is-ip-active (ip-id uint))
    (match (map-get? intellectual-property { ip-id: ip-id })
        ip-data (and
            (is-eq (get status ip-data) "active")
            (> (get expiry-block ip-data) stacks-block-height)
        )
        false
    )
)

(define-read-only (get-total-registered-ips)
    (var-get total-registered-ips)
)

(define-read-only (get-next-ip-id)
    (var-get next-ip-id)
)

(define-read-only (get-registration-fee)
    (var-get registration-fee)
)

(define-read-only (get-renewal-fee)
    (var-get renewal-fee)
)

(define-read-only (get-registration-status)
    (var-get registration-open)
)

(define-read-only (get-contract-owner)
    CONTRACT_OWNER
)

;; title: ip-registration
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

