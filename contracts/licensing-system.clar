;; Licensing System Contract
;; Manage IP licensing agreements and royalty payments

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_LICENSE_NOT_FOUND (err u201))
(define-constant ERR_INVALID_LICENSE (err u202))
(define-constant ERR_EXPIRED_LICENSE (err u203))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u204))
(define-constant ERR_INVALID_STATUS (err u205))
(define-constant ERR_INVALID_TERMS (err u206))
(define-constant ERR_ALREADY_EXISTS (err u207))
(define-constant ERR_PAYMENT_FAILED (err u208))

;; License Types
(define-constant LICENSE_TYPE_EXCLUSIVE "exclusive")
(define-constant LICENSE_TYPE_NON_EXCLUSIVE "non-exclusive")
(define-constant LICENSE_TYPE_SUBLICENSE "sublicense")
(define-constant LICENSE_TYPE_EVALUATION "evaluation")

;; Data Variables
(define-data-var next-license-id uint u1)
(define-data-var total-licenses uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5%
(define-data-var min-license-duration uint u144) ;; ~1 day in blocks
(define-data-var max-license-duration uint u525600) ;; ~1 year in blocks

;; Data Maps
(define-map licenses
    { license-id: uint }
    {
        ip-id: uint,
        licensor: principal,
        licensee: principal,
        license-type: (string-ascii 20),
        start-block: uint,
        end-block: uint,
        royalty-rate: uint, ;; basis points (100 = 1%)
        fixed-fee: uint,
        territory: (string-ascii 100),
        field-of-use: (string-ascii 200),
        status: (string-ascii 20),
        created-block: uint,
        total-royalties-paid: uint,
        payment-count: uint
    }
)

(define-map license-terms
    { license-id: uint }
    {
        sublicense-rights: bool,
        modification-rights: bool,
        distribution-rights: bool,
        commercial-use: bool,
        attribution-required: bool,
        termination-clause: (string-ascii 300),
        special-conditions: (string-ascii 500)
    }
)

(define-map royalty-payments
    { license-id: uint, payment-id: uint }
    {
        amount: uint,
        payment-date: uint,
        paid-by: principal,
        payment-period: (string-ascii 50),
        transaction-hash: (buff 32),
        platform-fee: uint
    }
)

(define-map license-revenue
    { licensor: principal, ip-id: uint }
    {
        total-earned: uint,
        total-licenses: uint,
        active-licenses: uint,
        average-royalty-rate: uint
    }
)

(define-map licensee-portfolio
    { licensee: principal }
    {
        license-list: (list 20 uint),
        total-licenses: uint,
        total-payments: uint,
        active-licenses: uint
    }
)

(define-map license-disputes
    { license-id: uint, dispute-id: uint }
    {
        complainant: principal,
        respondent: principal,
        dispute-type: (string-ascii 50),
        description: (string-ascii 500),
        status: (string-ascii 20),
        filed-date: uint,
        resolution-date: uint
    }
)

;; Admin Functions
(define-public (set-platform-fee-percentage (percentage uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= percentage u50) ERR_INVALID_TERMS) ;; Max 50%
        (var-set platform-fee-percentage percentage)
        (ok percentage)
    )
)

(define-public (set-license-duration-limits (min-duration uint) (max-duration uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (< min-duration max-duration) ERR_INVALID_TERMS)
        (var-set min-license-duration min-duration)
        (var-set max-license-duration max-duration)
        (ok { min: min-duration, max: max-duration })
    )
)

;; Core Licensing Functions
(define-public (create-license 
    (ip-id uint) 
    (licensee principal) 
    (license-type (string-ascii 20)) 
    (duration-blocks uint) 
    (royalty-rate uint) 
    (fixed-fee uint) 
    (territory (string-ascii 100)) 
    (field-of-use (string-ascii 200))
)
    (let
        (
            (license-id (var-get next-license-id))
            (start-block stacks-block-height)
            (end-block (+ stacks-block-height duration-blocks))
            (licensor tx-sender)
        )
        (asserts! (is-valid-license-type license-type) ERR_INVALID_TERMS)
        (asserts! (>= duration-blocks (var-get min-license-duration)) ERR_INVALID_TERMS)
        (asserts! (<= duration-blocks (var-get max-license-duration)) ERR_INVALID_TERMS)
        (asserts! (<= royalty-rate u10000) ERR_INVALID_TERMS) ;; Max 100%
        (asserts! (not (is-eq licensor licensee)) ERR_INVALID_TERMS)
        
        ;; Create license
        (map-set licenses
            { license-id: license-id }
            {
                ip-id: ip-id,
                licensor: licensor,
                licensee: licensee,
                license-type: license-type,
                start-block: start-block,
                end-block: end-block,
                royalty-rate: royalty-rate,
                fixed-fee: fixed-fee,
                territory: territory,
                field-of-use: field-of-use,
                status: "active",
                created-block: start-block,
                total-royalties-paid: u0,
                payment-count: u0
            }
        )
        
        ;; Update counters
        (var-set next-license-id (+ license-id u1))
        (var-set total-licenses (+ (var-get total-licenses) u1))
        
        ;; Update revenue tracking
        (update-license-revenue licensor ip-id "create")
        
        ;; Update licensee portfolio
        (update-licensee-portfolio licensee license-id "add")
        
        (ok license-id)
    )
)

(define-public (set-license-terms 
    (license-id uint) 
    (sublicense-rights bool) 
    (modification-rights bool) 
    (distribution-rights bool) 
    (commercial-use bool) 
    (attribution-required bool) 
    (termination-clause (string-ascii 300)) 
    (special-conditions (string-ascii 500))
)
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get licensor license-data)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status license-data) "active") ERR_INVALID_STATUS)
        
        (map-set license-terms
            { license-id: license-id }
            {
                sublicense-rights: sublicense-rights,
                modification-rights: modification-rights,
                distribution-rights: distribution-rights,
                commercial-use: commercial-use,
                attribution-required: attribution-required,
                termination-clause: termination-clause,
                special-conditions: special-conditions
            }
        )
        
        (ok true)
    )
)

(define-public (pay-royalty (license-id uint) (amount uint) (payment-period (string-ascii 50)))
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
            (payment-id (+ (get payment-count license-data) u1))
            (platform-fee (/ (* amount (var-get platform-fee-percentage)) u100))
            (licensor-amount (- amount platform-fee))
        )
        (asserts! (is-eq tx-sender (get licensee license-data)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status license-data) "active") ERR_INVALID_STATUS)
        (asserts! (<= stacks-block-height (get end-block license-data)) ERR_EXPIRED_LICENSE)
        (asserts! (> amount u0) ERR_INSUFFICIENT_PAYMENT)
        
        ;; Record payment
        (map-set royalty-payments
            { license-id: license-id, payment-id: payment-id }
            {
                amount: amount,
                payment-date: stacks-block-height,
                paid-by: tx-sender,
                payment-period: payment-period,
                transaction-hash: 0x00, ;; Would be actual tx hash in production
                platform-fee: platform-fee
            }
        )
        
        ;; Update license payment tracking
        (map-set licenses
            { license-id: license-id }
            (merge license-data {
                total-royalties-paid: (+ (get total-royalties-paid license-data) amount),
                payment-count: payment-id
            })
        )
        
        ;; Update revenue tracking
        (update-license-revenue (get licensor license-data) (get ip-id license-data) "payment")
        
        ;; Update licensee portfolio
        (update-licensee-portfolio tx-sender license-id "payment")
        
        (ok { payment-id: payment-id, licensor-amount: licensor-amount, platform-fee: platform-fee })
    )
)

(define-public (revoke-license (license-id uint) (reason (string-ascii 200)))
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get licensor license-data)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status license-data) "active") ERR_INVALID_STATUS)
        
        ;; Revoke license
        (map-set licenses
            { license-id: license-id }
            (merge license-data { status: "revoked" })
        )
        
        ;; Update revenue tracking
        (update-license-revenue (get licensor license-data) (get ip-id license-data) "revoke")
        
        ;; Update licensee portfolio
        (update-licensee-portfolio (get licensee license-data) license-id "revoke")
        
        (ok reason)
    )
)

(define-public (renew-license (license-id uint) (additional-blocks uint))
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
            (new-end-block (+ (get end-block license-data) additional-blocks))
        )
        (asserts! (is-eq tx-sender (get licensee license-data)) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status license-data) "active") ERR_INVALID_STATUS)
        (asserts! (> additional-blocks u0) ERR_INVALID_TERMS)
        
        ;; Update end block
        (map-set licenses
            { license-id: license-id }
            (merge license-data { end-block: new-end-block })
        )
        
        (ok new-end-block)
    )
)

(define-public (file-dispute (license-id uint) (dispute-type (string-ascii 50)) (description (string-ascii 500)))
    (let
        (
            (license-data (unwrap! (map-get? licenses { license-id: license-id }) ERR_LICENSE_NOT_FOUND))
            (dispute-id u1) ;; Simplified - would be incremental in production
            (complainant tx-sender)
            (respondent (if (is-eq tx-sender (get licensor license-data)) 
                (get licensee license-data) 
                (get licensor license-data)
            ))
        )
        (asserts! (or 
            (is-eq tx-sender (get licensor license-data)) 
            (is-eq tx-sender (get licensee license-data))
        ) ERR_UNAUTHORIZED)
        
        (map-set license-disputes
            { license-id: license-id, dispute-id: dispute-id }
            {
                complainant: complainant,
                respondent: respondent,
                dispute-type: dispute-type,
                description: description,
                status: "filed",
                filed-date: stacks-block-height,
                resolution-date: u0
            }
        )
        
        (ok dispute-id)
    )
)

;; Helper Functions
(define-private (is-valid-license-type (license-type (string-ascii 20)))
    (or
        (is-eq license-type LICENSE_TYPE_EXCLUSIVE)
        (is-eq license-type LICENSE_TYPE_NON_EXCLUSIVE)
        (is-eq license-type LICENSE_TYPE_SUBLICENSE)
        (is-eq license-type LICENSE_TYPE_EVALUATION)
    )
)

(define-private (update-license-revenue (licensor principal) (ip-id uint) (action (string-ascii 20)))
    (let
        (
            (current-revenue (default-to
                { total-earned: u0, total-licenses: u0, active-licenses: u0, average-royalty-rate: u0 }
                (map-get? license-revenue { licensor: licensor, ip-id: ip-id })
            ))
        )
        (if (is-eq action "create")
            (map-set license-revenue
                { licensor: licensor, ip-id: ip-id }
                (merge current-revenue {
                    total-licenses: (+ (get total-licenses current-revenue) u1),
                    active-licenses: (+ (get active-licenses current-revenue) u1)
                })
            )
            (if (is-eq action "payment")
                (map-set license-revenue
                    { licensor: licensor, ip-id: ip-id }
                    current-revenue ;; Would update total-earned in production
                )
                (if (is-eq action "revoke")
                    (map-set license-revenue
                        { licensor: licensor, ip-id: ip-id }
                        (merge current-revenue {
                            active-licenses: (- (get active-licenses current-revenue) u1)
                        })
                    )
                    true
                )
            )
        )
        true
    )
)

(define-private (update-licensee-portfolio (licensee principal) (license-id uint) (action (string-ascii 20)))
    (let
        (
            (current-portfolio (default-to
                { license-list: (list), total-licenses: u0, total-payments: u0, active-licenses: u0 }
                (map-get? licensee-portfolio { licensee: licensee })
            ))
        )
        (if (is-eq action "add")
            (let
                (
                    (updated-list (unwrap! (as-max-len? (append (get license-list current-portfolio) license-id) u20) false))
                )
                (map-set licensee-portfolio
                    { licensee: licensee }
                    {
                        license-list: updated-list,
                        total-licenses: (+ (get total-licenses current-portfolio) u1),
                        total-payments: (get total-payments current-portfolio),
                        active-licenses: (+ (get active-licenses current-portfolio) u1)
                    }
                )
                true
            )
            (if (is-eq action "payment")
                (map-set licensee-portfolio
                    { licensee: licensee }
                    (merge current-portfolio {
                        total-payments: (+ (get total-payments current-portfolio) u1)
                    })
                )
                (if (is-eq action "revoke")
                    (map-set licensee-portfolio
                        { licensee: licensee }
                        (merge current-portfolio {
                            active-licenses: (- (get active-licenses current-portfolio) u1)
                        })
                    )
                    true
                )
            )
        )
    )
)

;; Read-only Functions
(define-read-only (get-license-details (license-id uint))
    (map-get? licenses { license-id: license-id })
)

(define-read-only (get-license-terms (license-id uint))
    (map-get? license-terms { license-id: license-id })
)

(define-read-only (get-royalty-payment (license-id uint) (payment-id uint))
    (map-get? royalty-payments { license-id: license-id, payment-id: payment-id })
)

(define-read-only (get-license-revenue (licensor principal) (ip-id uint))
    (map-get? license-revenue { licensor: licensor, ip-id: ip-id })
)

(define-read-only (get-licensee-portfolio (licensee principal))
    (map-get? licensee-portfolio { licensee: licensee })
)

(define-read-only (get-license-dispute (license-id uint) (dispute-id uint))
    (map-get? license-disputes { license-id: license-id, dispute-id: dispute-id })
)

(define-read-only (is-license-active (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-data (and
            (is-eq (get status license-data) "active")
            (> (get end-block license-data) stacks-block-height)
        )
        false
    )
)

(define-read-only (get-license-status (license-id uint))
    (match (map-get? licenses { license-id: license-id })
        license-data {
            status: (get status license-data),
            active: (and
                (is-eq (get status license-data) "active")
                (> (get end-block license-data) stacks-block-height)
            ),
            expires-at: (get end-block license-data),
            total-paid: (get total-royalties-paid license-data)
        }
        {
            status: "not-found",
            active: false,
            expires-at: u0,
            total-paid: u0
        }
    )
)

(define-read-only (get-total-licenses)
    (var-get total-licenses)
)

(define-read-only (get-next-license-id)
    (var-get next-license-id)
)

(define-read-only (get-platform-fee-percentage)
    (var-get platform-fee-percentage)
)

(define-read-only (get-license-duration-limits)
    {
        min-duration: (var-get min-license-duration),
        max-duration: (var-get max-license-duration)
    }
)

(define-read-only (get-contract-owner)
    CONTRACT_OWNER
)

;; title: licensing-system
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

