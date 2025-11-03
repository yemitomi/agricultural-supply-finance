;; Loan Manager Contract
;; Manages agricultural loans with harvest-based terms and weather risk assessment

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-invalid-terms (err u105))
(define-constant err-loan-active (err u106))
(define-constant err-loan-defaulted (err u107))
(define-constant err-insufficient-collateral (err u108))
(define-constant err-payment-failed (err u109))
(define-constant err-already-repaid (err u110))

;; Data Variables
(define-data-var loan-nonce uint u0)
(define-data-var total-loans-issued uint u0)
(define-data-var total-amount-disbursed uint u0)
(define-data-var total-amount-repaid uint u0)
(define-data-var platform-fee-rate uint u250) ;; 2.5% in basis points

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    amount: uint,
    collateral-amount: uint,
    interest-rate: uint,
    term-length: uint,
    disbursement-date: uint,
    due-date: uint,
    amount-repaid: uint,
    status: (string-ascii 20),
    crop-type: (string-ascii 50),
    expected-yield: uint,
    weather-risk-score: uint
  }
)

(define-map borrower-loans
  { borrower: principal }
  { loan-ids: (list 100 uint), active-count: uint }
)

(define-map repayment-schedule
  { loan-id: uint, installment-number: uint }
  {
    amount-due: uint,
    due-date: uint,
    amount-paid: uint,
    paid: bool
  }
)

(define-map collateral-records
  { loan-id: uint }
  {
    collateral-type: (string-ascii 50),
    valuation: uint,
    status: (string-ascii 20),
    locked-date: uint
  }
)

(define-map weather-data
  { loan-id: uint }
  {
    region: (string-ascii 50),
    risk-level: uint,
    last-updated: uint,
    rainfall-index: uint,
    temperature-index: uint
  }
)

;; Read-only functions
(define-read-only (get-loan (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-borrower-loans (borrower principal))
  (default-to 
    { loan-ids: (list), active-count: u0 }
    (map-get? borrower-loans { borrower: borrower })
  )
)

(define-read-only (get-repayment-details (loan-id uint) (installment uint))
  (map-get? repayment-schedule { loan-id: loan-id, installment-number: installment })
)

(define-read-only (get-collateral-info (loan-id uint))
  (map-get? collateral-records { loan-id: loan-id })
)

(define-read-only (get-weather-info (loan-id uint))
  (map-get? weather-data { loan-id: loan-id })
)

(define-read-only (get-platform-stats)
  {
    total-loans: (var-get total-loans-issued),
    total-disbursed: (var-get total-amount-disbursed),
    total-repaid: (var-get total-amount-repaid),
    fee-rate: (var-get platform-fee-rate)
  }
)

(define-read-only (calculate-loan-payment (amount uint) (interest-rate uint) (term uint))
  (let
    (
      (interest-amount (/ (* amount interest-rate) u10000))
      (total-amount (+ amount interest-amount))
      (installment-amount (/ total-amount term))
    )
    {
      total-repayment: total-amount,
      installment-amount: installment-amount,
      interest-amount: interest-amount
    }
  )
)

(define-read-only (check-loan-status (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data (ok (get status loan-data))
    err-not-found
  )
)

;; Private functions
(define-private (add-loan-to-borrower (borrower principal) (loan-id uint))
  (let
    (
      (current-data (get-borrower-loans borrower))
      (current-loans (get loan-ids current-data))
      (current-count (get active-count current-data))
    )
    (map-set borrower-loans
      { borrower: borrower }
      {
        loan-ids: (unwrap-panic (as-max-len? (append current-loans loan-id) u100)),
        active-count: (+ current-count u1)
      }
    )
  )
)

;; Public functions
(define-public (create-loan 
    (amount uint)
    (collateral-amount uint)
    (interest-rate uint)
    (term-length uint)
    (crop-type (string-ascii 50))
    (expected-yield uint)
    (weather-risk-score uint)
  )
  (let
    (
      (loan-id (+ (var-get loan-nonce) u1))
      (current-block stacks-block-height)
      (due-date (+ current-block term-length))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (> collateral-amount u0) err-insufficient-collateral)
    (asserts! (>= collateral-amount (/ (* amount u120) u100)) err-insufficient-collateral)
    (asserts! (<= interest-rate u5000) err-invalid-terms)
    (asserts! (> term-length u0) err-invalid-terms)
    
    (map-set loans
      { loan-id: loan-id }
      {
        borrower: tx-sender,
        amount: amount,
        collateral-amount: collateral-amount,
        interest-rate: interest-rate,
        term-length: term-length,
        disbursement-date: current-block,
        due-date: due-date,
        amount-repaid: u0,
        status: "active",
        crop-type: crop-type,
        expected-yield: expected-yield,
        weather-risk-score: weather-risk-score
      }
    )
    
    (add-loan-to-borrower tx-sender loan-id)
    (var-set loan-nonce loan-id)
    (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
    (var-set total-amount-disbursed (+ (var-get total-amount-disbursed) amount))
    
    (ok loan-id)
  )
)

(define-public (make-repayment (loan-id uint) (amount uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
      (current-repaid (get amount-repaid loan))
      (new-amount-repaid (+ current-repaid amount))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
    (asserts! (is-eq (get status loan) "active") err-already-repaid)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan { amount-repaid: new-amount-repaid })
    )
    
    (var-set total-amount-repaid (+ (var-get total-amount-repaid) amount))
    (ok true)
  )
)

(define-public (complete-loan (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
    (asserts! (is-eq (get status loan) "active") err-already-repaid)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: "completed" })
    )
    
    (ok true)
  )
)

(define-public (record-collateral
    (loan-id uint)
    (collateral-type (string-ascii 50))
    (valuation uint)
  )
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) err-unauthorized)
    
    (map-set collateral-records
      { loan-id: loan-id }
      {
        collateral-type: collateral-type,
        valuation: valuation,
        status: "locked",
        locked-date: stacks-block-height
      }
    )
    (ok true)
  )
)

(define-public (update-weather-data
    (loan-id uint)
    (region (string-ascii 50))
    (risk-level uint)
    (rainfall-index uint)
    (temperature-index uint)
  )
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set weather-data
      { loan-id: loan-id }
      {
        region: region,
        risk-level: risk-level,
        last-updated: stacks-block-height,
        rainfall-index: rainfall-index,
        temperature-index: temperature-index
      }
    )
    (ok true)
  )
)

(define-public (mark-loan-defaulted (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> stacks-block-height (get due-date loan)) err-loan-active)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: "defaulted" })
    )
    (ok true)
  )
)

(define-public (set-platform-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u1000) err-invalid-terms)
    (var-set platform-fee-rate new-rate)
    (ok true)
  )
)

;; title: loan-manager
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

