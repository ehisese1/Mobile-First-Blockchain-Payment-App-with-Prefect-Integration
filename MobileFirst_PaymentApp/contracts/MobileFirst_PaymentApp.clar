;; Mobile-First Blockchain Payment App Smart Contract
;; Built for Clarinet without block-height dependency and get-stx-account

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-PAYMENT-NOT-FOUND (err u103))
(define-constant ERR-PAYMENT-ALREADY-PROCESSED (err u104))
(define-constant ERR-INVALID-RECIPIENT (err u105))
(define-constant ERR-USER-NOT-REGISTERED (err u106))
(define-constant ERR-INVALID-PIN (err u107))
(define-constant ERR-ACCOUNT-LOCKED (err u108))

;; Data Variables
(define-data-var payment-counter uint u0)
(define-data-var transaction-fee uint u1000) ;; 0.001 STX in microSTX
(define-data-var max-daily-limit uint u1000000000) ;; 1000 STX in microSTX
(define-data-var timestamp-seed uint u1000000) ;; Seed for timestamp generation

;; User Registration and Profile Management
(define-map users 
  principal 
  {
    mobile-number: (string-ascii 15),
    pin-hash: (buff 32),
    is-verified: bool,
    registration-timestamp: uint,
    failed-attempts: uint,
    is-locked: bool,
    daily-spent: uint,
    last-reset-day: uint
  }
)

;; Mobile Number to Principal Mapping
(define-map mobile-to-principal (string-ascii 15) principal)

;; Payment Records
(define-map payments
  uint
  {
    sender: principal,
    recipient: principal,
    amount: uint,
    memo: (string-ascii 100),
    timestamp: uint,
    status: (string-ascii 10), ;; "pending", "completed", "failed"
    payment-type: (string-ascii 20), ;; "p2p", "merchant", "utility"
    mobile-reference: (optional (string-ascii 15))
  }
)

;; Merchant Management
(define-map merchants
  principal
  {
    business-name: (string-ascii 50),
    category: (string-ascii 30),
    is-verified: bool,
    qr-code-data: (string-ascii 200)
  }
)

;; Prefect Integration - Workflow States
(define-map workflow-states
  (string-ascii 50) ;; workflow-id
  {
    status: (string-ascii 20),
    data: (string-ascii 500),
    last-updated: uint,
    next-action: (string-ascii 100)
  }
)

;; Utility Functions
(define-private (get-current-timestamp)
  ;; Generate unique timestamps using contract state
  (let ((current-timestamp (var-get timestamp-seed)))
    (var-set timestamp-seed (+ current-timestamp u1))
    current-timestamp
  )
)

(define-private (calculate-day-number (timestamp uint))
  (/ timestamp u86400) ;; Approximate day number (86400 seconds per day)
)

;; User Registration
(define-public (register-user (mobile-number (string-ascii 15)) (pin-hash (buff 32)))
  (let (
    (current-time (get-current-timestamp))
  )
    (asserts! (is-none (map-get? users tx-sender)) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? mobile-to-principal mobile-number)) ERR-UNAUTHORIZED)
    
    (map-set users tx-sender {
      mobile-number: mobile-number,
      pin-hash: pin-hash,
      is-verified: false,
      registration-timestamp: current-time,
      failed-attempts: u0,
      is-locked: false,
      daily-spent: u0,
      last-reset-day: (calculate-day-number current-time)
    })
    
    (map-set mobile-to-principal mobile-number tx-sender)
    (ok true)
  )
)

;; Verify User (Admin function for KYC completion)
(define-public (verify-user (user principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (match (map-get? users user)
      user-data (begin
        (map-set users user (merge user-data { is-verified: true }))
        (ok true)
      )
      ERR-USER-NOT-REGISTERED
    )
  )
)

;; PIN Verification
(define-private (verify-pin (user principal) (pin-hash (buff 32)))
  (match (map-get? users user)
    user-data 
    (if (and 
          (not (get is-locked user-data))
          (is-eq (get pin-hash user-data) pin-hash))
      (begin
        ;; Reset failed attempts on successful PIN verification
        (map-set users user (merge user-data { failed-attempts: u0 }))
        (ok true)
      )
      (begin
        ;; Increment failed attempts
        (let ((new-attempts (+ (get failed-attempts user-data) u1)))
          (map-set users user (merge user-data { 
            failed-attempts: new-attempts,
            is-locked: (>= new-attempts u3)
          }))
        )
        ERR-INVALID-PIN
      )
    )
    ERR-USER-NOT-REGISTERED
  )
)

;; Check and Update Daily Spending Limit
(define-private (check-daily-limit (user principal) (amount uint))
  (match (map-get? users user)
    user-data
    (let (
      (current-day (calculate-day-number (get-current-timestamp)))
      (last-reset-day (get last-reset-day user-data))
      (current-daily-spent (if (is-eq current-day last-reset-day) 
                            (get daily-spent user-data) 
                            u0))
      (new-daily-spent (+ current-daily-spent amount))
    )
      (if (<= new-daily-spent (var-get max-daily-limit))
        (begin
          (map-set users user (merge user-data {
            daily-spent: new-daily-spent,
            last-reset-day: current-day
          }))
          (ok true)
        )
        ERR-INVALID-AMOUNT
      )
    )
    ERR-USER-NOT-REGISTERED
  )
)

;; Create Payment
(define-public (create-payment 
  (recipient principal) 
  (amount uint) 
  (memo (string-ascii 100))
  (payment-type (string-ascii 20))
  (pin-hash (buff 32))
  (mobile-reference (optional (string-ascii 15))))
  
  (let (
    (payment-id (+ (var-get payment-counter) u1))
    (total-amount (+ amount (var-get transaction-fee)))
    (current-time (get-current-timestamp))
  )
    ;; Validations
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq tx-sender recipient)) ERR-INVALID-RECIPIENT)
    (try! (verify-pin tx-sender pin-hash))
    (try! (check-daily-limit tx-sender amount))
    
    ;; Check sender balance
    (asserts! (>= (stx-get-balance tx-sender) total-amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Create payment record
    (map-set payments payment-id {
      sender: tx-sender,
      recipient: recipient,
      amount: amount,
      memo: memo,
      timestamp: current-time,
      status: "pending",
      payment-type: payment-type,
      mobile-reference: mobile-reference
    })
    
    (var-set payment-counter payment-id)
    (ok payment-id)
  )
)

;; Process Payment (Execute the actual STX transfer)
(define-public (process-payment (payment-id uint))
  (match (map-get? payments payment-id)
    payment-data
    (if (is-eq (get status payment-data) "pending")
      (let (
        (amount (get amount payment-data))
        (recipient (get recipient payment-data))
        (fee (var-get transaction-fee))
      )
        ;; Transfer STX to recipient
        (match (stx-transfer? amount tx-sender recipient)
          success (begin
            ;; Transfer fee to contract owner
            (match (stx-transfer? fee tx-sender CONTRACT-OWNER)
              fee-success (begin
                ;; Update payment status
                (map-set payments payment-id 
                  (merge payment-data { status: "completed" }))
                (ok payment-id)
              )
              fee-error (begin
                (map-set payments payment-id 
                  (merge payment-data { status: "failed" }))
                (err fee-error)
              )
            )
          )
          error (begin
            (map-set payments payment-id 
              (merge payment-data { status: "failed" }))
            (err error)
          )
        )
      )
      ERR-PAYMENT-ALREADY-PROCESSED
    )
    ERR-PAYMENT-NOT-FOUND
  )
)

;; Mobile-to-Mobile Payment (using mobile numbers)
(define-public (send-to-mobile 
  (recipient-mobile (string-ascii 15))
  (amount uint)
  (memo (string-ascii 100))
  (pin-hash (buff 32)))
  
  (match (map-get? mobile-to-principal recipient-mobile)
    recipient-principal
    (create-payment recipient-principal amount memo "p2p" pin-hash (some recipient-mobile))
    ERR-INVALID-RECIPIENT
  )
)

;; Merchant Registration
(define-public (register-merchant 
  (business-name (string-ascii 50))
  (category (string-ascii 30))
  (qr-code-data (string-ascii 200)))
  
  (begin
    (map-set merchants tx-sender {
      business-name: business-name,
      category: category,
      is-verified: false,
      qr-code-data: qr-code-data
    })
    (ok true)
  )
)

;; QR Code Payment
(define-public (pay-qr-code 
  (merchant principal)
  (amount uint)
  (pin-hash (buff 32)))
  
  (match (map-get? merchants merchant)
    merchant-data
    (if (get is-verified merchant-data)
      (create-payment merchant amount "QR Payment" "merchant" pin-hash none)
      ERR-UNAUTHORIZED
    )
    ERR-INVALID-RECIPIENT
  )
)

;; Prefect Workflow Integration
(define-public (create-workflow 
  (workflow-id (string-ascii 50))
  (initial-data (string-ascii 500))
  (next-action (string-ascii 100)))
  
  (let (
    (current-time (get-current-timestamp))
  )
    (map-set workflow-states workflow-id {
      status: "initialized",
      data: initial-data,
      last-updated: current-time,
      next-action: next-action
    })
    (ok workflow-id)
  )
)

(define-public (update-workflow-status 
  (workflow-id (string-ascii 50))
  (new-status (string-ascii 20))
  (new-data (string-ascii 500))
  (next-action (string-ascii 100)))
  
  (match (map-get? workflow-states workflow-id)
    workflow-data
    (let (
      (current-time (get-current-timestamp))
    )
      (map-set workflow-states workflow-id {
        status: new-status,
        data: new-data,
        last-updated: current-time,
        next-action: next-action
      })
      (ok true)
    )
    (err u404)
  )
)

;; Utility Bill Payment Integration
(define-public (pay-utility-bill 
  (utility-provider principal)
  (account-number (string-ascii 50))
  (amount uint)
  (pin-hash (buff 32)))
  
  (create-payment 
    utility-provider 
    amount 
    account-number 
    "utility" 
    pin-hash 
    none
  )
)

;; Read-only functions
(define-read-only (get-user-profile (user principal))
  (map-get? users user)
)

(define-read-only (get-payment-details (payment-id uint))
  (map-get? payments payment-id)
)

(define-read-only (get-merchant-info (merchant principal))
  (map-get? merchants merchant)
)

(define-read-only (get-workflow-status (workflow-id (string-ascii 50)))
  (map-get? workflow-states workflow-id)
)

(define-read-only (get-user-by-mobile (mobile-number (string-ascii 15)))
  (map-get? mobile-to-principal mobile-number)
)

(define-read-only (get-transaction-fee)
  (var-get transaction-fee)
)

(define-read-only (get-daily-limit)
  (var-get max-daily-limit)
)

(define-read-only (get-current-timestamp-public)
  (var-get timestamp-seed)
)

;; Admin Functions
(define-public (set-transaction-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set transaction-fee new-fee)
    (ok true)
  )
)

(define-public (set-daily-limit (new-limit uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set max-daily-limit new-limit)
    (ok true)
  )
)

(define-public (unlock-user (user principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (match (map-get? users user)
      user-data (begin
        (map-set users user (merge user-data { 
          is-locked: false,
          failed-attempts: u0
        }))
        (ok true)
      )
      ERR-USER-NOT-REGISTERED
    )
  )
)

(define-public (verify-merchant (merchant principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (match (map-get? merchants merchant)
      merchant-data (begin
        (map-set merchants merchant (merge merchant-data { is-verified: true }))
        (ok true)
      )
      ERR-INVALID-RECIPIENT
    )
  )
)

;; Emergency Functions
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    ;; Implementation for pausing contract functionality
    (ok true)
  )
)

(define-public (reset-timestamp-seed (new-seed uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set timestamp-seed new-seed)
    (ok true)
  )
)