;; Humanitarian Fund Distributor Contract
;; Ensures transparent and efficient distribution of disaster relief funds
;; Manages donor contributions with full accountability tracking
;; Implements automated disbursement based on verified needs assessments
;; Provides real-time impact reporting to contributors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-insufficient-funds (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-already-processed (err u107))
(define-constant min-donation-amount u1000000) ;; 1 STX minimum
(define-constant max-fund-cap u100000000000) ;; 100,000 STX max per fund

;; Data Variables
(define-data-var next-fund-id uint u1)
(define-data-var next-donation-id uint u1)
(define-data-var next-disbursement-id uint u1)
(define-data-var total-funds-raised uint u0)
(define-data-var total-funds-disbursed uint u0)
(define-data-var contract-fee-percentage uint u200) ;; 2% fee

;; Emergency Fund Structure
(define-map emergency-funds
    { fund-id: uint }
    {
        name: (string-ascii 64),
        description: (string-ascii 256),
        target-amount: uint,
        raised-amount: uint,
        disbursed-amount: uint,
        creator: principal,
        status: (string-ascii 20), ;; "active", "paused", "completed", "closed"
        created-at: uint,
        deadline: uint,
        priority-level: uint, ;; 1-5 (5 highest priority)
        verified: bool,
        region: (string-ascii 64)
    }
)

;; Donation Structure
(define-map donations
    { donation-id: uint }
    {
        fund-id: uint,
        donor: principal,
        amount: uint,
        message: (optional (string-ascii 256)),
        timestamp: uint,
        anonymous: bool,
        allocation-preference: (optional (string-ascii 64))
    }
)

;; Disbursement Structure
(define-map disbursements
    { disbursement-id: uint }
    {
        fund-id: uint,
        recipient: principal,
        amount: uint,
        purpose: (string-ascii 256),
        status: (string-ascii 20), ;; "pending", "approved", "disbursed", "rejected"
        requested-by: principal,
        approved-by: (optional principal),
        timestamp: uint,
        verification-hash: (optional (buff 32)),
        impact-metrics: (optional (string-ascii 256))
    }
)

;; Donor Tracking
(define-map donor-profiles
    { donor: principal }
    {
        total-donated: uint,
        donation-count: uint,
        first-donation: uint,
        last-donation: uint,
        preferred-regions: (list 5 (string-ascii 64)),
        verification-level: uint ;; 0-3 (3 highest)
    }
)

;; Impact Reports
(define-map impact-reports
    { fund-id: uint }
    {
        beneficiaries-reached: uint,
        resources-distributed: (string-ascii 256),
        completion-percentage: uint,
        last-updated: uint,
        reporter: principal,
        verification-status: bool,
        documentation-url: (optional (string-ascii 256))
    }
)

;; Fund Authorization (for verified organizations)
(define-map authorized-organizations
    { organization: principal }
    {
        name: (string-ascii 64),
        verification-level: uint,
        authorized-at: uint,
        authorized-by: principal,
        max-fund-limit: uint,
        total-funds-managed: uint
    }
)

;; Public Functions

;; Create new emergency fund
(define-public (create-emergency-fund 
    (name (string-ascii 64))
    (description (string-ascii 256))
    (target-amount uint)
    (deadline uint)
    (priority-level uint)
    (region (string-ascii 64)))
    (let
        (
            (fund-id (var-get next-fund-id))
            (caller tx-sender)
        )
        (asserts! (> target-amount u0) err-invalid-amount)
        (asserts! (<= target-amount max-fund-cap) err-invalid-amount)
        (asserts! (<= priority-level u5) err-invalid-amount)
        (asserts! (> deadline stacks-block-height) err-invalid-amount)
        
        (map-set emergency-funds
            { fund-id: fund-id }
            {
                name: name,
                description: description,
                target-amount: target-amount,
                raised-amount: u0,
                disbursed-amount: u0,
                creator: caller,
                status: "active",
                created-at: stacks-block-height,
                deadline: deadline,
                priority-level: priority-level,
                verified: false,
                region: region
            }
        )
        
        (var-set next-fund-id (+ fund-id u1))
        (ok fund-id)
    )
)

;; Make donation to emergency fund
(define-public (donate-to-fund 
    (fund-id uint) 
    (amount uint)
    (message (optional (string-ascii 256)))
    (anonymous bool)
    (allocation-preference (optional (string-ascii 64))))
    (let
        (
            (donation-id (var-get next-donation-id))
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: fund-id }) err-not-found))
            (caller tx-sender)
        )
        (asserts! (>= amount min-donation-amount) err-invalid-amount)
        (asserts! (is-eq (get status fund-data) "active") err-invalid-status)
        (asserts! (< stacks-block-height (get deadline fund-data)) err-invalid-status)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? amount caller (as-contract tx-sender)))
        
        ;; Update fund raised amount
        (map-set emergency-funds
            { fund-id: fund-id }
            (merge fund-data { raised-amount: (+ (get raised-amount fund-data) amount) })
        )
        
        ;; Record donation
        (map-set donations
            { donation-id: donation-id }
            {
                fund-id: fund-id,
                donor: caller,
                amount: amount,
                message: message,
                timestamp: stacks-block-height,
                anonymous: anonymous,
                allocation-preference: allocation-preference
            }
        )
        
        ;; Update donor profile
        (update-donor-profile caller amount)
        
        ;; Update global totals
        (var-set total-funds-raised (+ (var-get total-funds-raised) amount))
        (var-set next-donation-id (+ donation-id u1))
        
        (ok donation-id)
    )
)

;; Request disbursement from fund
(define-public (request-disbursement 
    (fund-id uint)
    (amount uint)
    (purpose (string-ascii 256))
    (verification-hash (optional (buff 32))))
    (let
        (
            (disbursement-id (var-get next-disbursement-id))
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: fund-id }) err-not-found))
            (caller tx-sender)
        )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (<= amount (- (get raised-amount fund-data) (get disbursed-amount fund-data))) err-insufficient-funds)
        
        ;; Record disbursement request
        (map-set disbursements
            { disbursement-id: disbursement-id }
            {
                fund-id: fund-id,
                recipient: caller,
                amount: amount,
                purpose: purpose,
                status: "pending",
                requested-by: caller,
                approved-by: none,
                timestamp: stacks-block-height,
                verification-hash: verification-hash,
                impact-metrics: none
            }
        )
        
        (var-set next-disbursement-id (+ disbursement-id u1))
        (ok disbursement-id)
    )
)

;; Approve disbursement (only by fund creator or authorized organization)
(define-public (approve-disbursement (disbursement-id uint))
    (let
        (
            (disbursement-data (unwrap! (map-get? disbursements { disbursement-id: disbursement-id }) err-not-found))
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: (get fund-id disbursement-data) }) err-not-found))
            (caller tx-sender)
        )
        (asserts! (is-eq (get status disbursement-data) "pending") err-invalid-status)
        (asserts! (or (is-eq caller (get creator fund-data)) 
                     (is-some (map-get? authorized-organizations { organization: caller }))) 
                 err-unauthorized)
        
        ;; Update disbursement status
        (map-set disbursements
            { disbursement-id: disbursement-id }
            (merge disbursement-data 
                { 
                    status: "approved",
                    approved-by: (some caller)
                }
            )
        )
        
        (ok true)
    )
)

;; Execute approved disbursement
(define-public (execute-disbursement (disbursement-id uint))
    (let
        (
            (disbursement-data (unwrap! (map-get? disbursements { disbursement-id: disbursement-id }) err-not-found))
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: (get fund-id disbursement-data) }) err-not-found))
            (amount (get amount disbursement-data))
            (fee-amount (/ (* amount (var-get contract-fee-percentage)) u10000))
            (net-amount (- amount fee-amount))
        )
        (asserts! (is-eq (get status disbursement-data) "approved") err-invalid-status)
        
        ;; Transfer funds to recipient
        (try! (as-contract (stx-transfer? net-amount tx-sender (get recipient disbursement-data))))
        
        ;; Transfer fee to contract owner
        (try! (as-contract (stx-transfer? fee-amount tx-sender contract-owner)))
        
        ;; Update disbursement status
        (map-set disbursements
            { disbursement-id: disbursement-id }
            (merge disbursement-data { status: "disbursed" })
        )
        
        ;; Update fund disbursed amount
        (map-set emergency-funds
            { fund-id: (get fund-id disbursement-data) }
            (merge fund-data { disbursed-amount: (+ (get disbursed-amount fund-data) amount) })
        )
        
        ;; Update global total
        (var-set total-funds-disbursed (+ (var-get total-funds-disbursed) amount))
        
        (ok net-amount)
    )
)

;; Update impact report for fund
(define-public (update-impact-report 
    (fund-id uint)
    (beneficiaries-reached uint)
    (resources-distributed (string-ascii 256))
    (completion-percentage uint)
    (documentation-url (optional (string-ascii 256))))
    (let
        (
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: fund-id }) err-not-found))
            (caller tx-sender)
        )
        (asserts! (or (is-eq caller (get creator fund-data))
                     (is-some (map-get? authorized-organizations { organization: caller })))
                 err-unauthorized)
        (asserts! (<= completion-percentage u100) err-invalid-amount)
        
        (map-set impact-reports
            { fund-id: fund-id }
            {
                beneficiaries-reached: beneficiaries-reached,
                resources-distributed: resources-distributed,
                completion-percentage: completion-percentage,
                last-updated: stacks-block-height,
                reporter: caller,
                verification-status: false,
                documentation-url: documentation-url
            }
        )
        
        (ok true)
    )
)

;; Admin function to verify fund
(define-public (verify-fund (fund-id uint))
    (let
        (
            (fund-data (unwrap! (map-get? emergency-funds { fund-id: fund-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set emergency-funds
            { fund-id: fund-id }
            (merge fund-data { verified: true })
        )
        
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-fund-details (fund-id uint))
    (map-get? emergency-funds { fund-id: fund-id })
)

(define-read-only (get-donation-details (donation-id uint))
    (map-get? donations { donation-id: donation-id })
)

(define-read-only (get-disbursement-details (disbursement-id uint))
    (map-get? disbursements { disbursement-id: disbursement-id })
)

(define-read-only (get-donor-profile (donor principal))
    (map-get? donor-profiles { donor: donor })
)

(define-read-only (get-impact-report (fund-id uint))
    (map-get? impact-reports { fund-id: fund-id })
)

(define-read-only (get-contract-stats)
    {
        total-funds-raised: (var-get total-funds-raised),
        total-funds-disbursed: (var-get total-funds-disbursed),
        next-fund-id: (var-get next-fund-id),
        contract-fee-percentage: (var-get contract-fee-percentage)
    }
)

(define-read-only (get-fund-balance (fund-id uint))
    (match (map-get? emergency-funds { fund-id: fund-id })
        fund-data (- (get raised-amount fund-data) (get disbursed-amount fund-data))
        u0
    )
)

;; Private functions

(define-private (update-donor-profile (donor principal) (amount uint))
    (let
        (
            (existing-profile (default-to 
                {
                    total-donated: u0,
                    donation-count: u0,
                    first-donation: stacks-block-height,
                    last-donation: stacks-block-height,
                    preferred-regions: (list),
                    verification-level: u0
                }
                (map-get? donor-profiles { donor: donor })
            ))
        )
        (map-set donor-profiles
            { donor: donor }
            (merge existing-profile
                {
                    total-donated: (+ (get total-donated existing-profile) amount),
                    donation-count: (+ (get donation-count existing-profile) u1),
                    last-donation: stacks-block-height
                }
            )
        )
        true
    )
)
