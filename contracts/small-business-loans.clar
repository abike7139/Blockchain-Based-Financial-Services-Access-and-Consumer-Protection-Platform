;; Small Business Loan Facilitation Contract
;; Connects entrepreneurs with appropriate funding sources

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-INVALID-INPUT (err u401))
(define-constant ERR-APPLICATION-NOT-FOUND (err u402))
(define-constant ERR-LENDER-NOT-FOUND (err u403))
(define-constant ERR-ALREADY-MATCHED (err u404))

;; Data Variables
(define-data-var next-application-id uint u1)
(define-data-var next-lender-id uint u1)
(define-data-var matching-fee uint u500000) ;; 0.5 STX fee for loan matching

;; Data Maps
(define-map loan-applications
  { application-id: uint }
  {
    business-owner: principal,
    business-name: (string-ascii 100),
    business-type: (string-ascii 50),
    loan-amount: uint,
    loan-purpose: (string-ascii 200),
    credit-score: uint,
    annual-revenue: uint,
    years-in-business: uint,
    collateral-available: bool,
    status: (string-ascii 20), ;; "pending", "matched", "approved", "denied", "funded"
    application-date: uint
  }
)

(define-map registered-lenders
  { lender-id: uint }
  {
    lender-name: (string-ascii 100),
    lender-type: (string-ascii 30), ;; "bank", "credit-union", "alternative", "peer-to-peer"
    min-loan-amount: uint,
    max-loan-amount: uint,
    min-credit-score: uint,
    interest-rate-range: { min: uint, max: uint }, ;; basis points
    specialties: (list 5 (string-ascii 50)),
    active: bool,
    total-loans: uint,
    success-rate: uint
  }
)

(define-map loan-matches
  { application-id: uint, lender-id: uint }
  {
    match-score: uint, ;; 0-100 compatibility score
    match-date: uint,
    lender-response: (optional (string-ascii 20)), ;; "interested", "not-interested", "approved", "denied"
    terms-offered: (optional {
      interest-rate: uint,
      term-months: uint,
      fees: uint
    })
  }
)

(define-map business-profiles
  { business-owner: principal }
  {
    total-applications: uint,
    successful-matches: uint,
    funded-loans: uint,
    total-funded-amount: uint,
    average-interest-rate: uint
  }
)

(define-map lender-statistics
  { lender-id: uint }
  {
    applications-reviewed: uint,
    loans-approved: uint,
    loans-funded: uint,
    total-amount-funded: uint,
    average-approval-time: uint
  }
)

;; Read-only functions
(define-read-only (get-loan-application (application-id uint))
  (map-get? loan-applications { application-id: application-id })
)

(define-read-only (get-registered-lender (lender-id uint))
  (map-get? registered-lenders { lender-id: lender-id })
)

(define-read-only (get-loan-match (application-id uint) (lender-id uint))
  (map-get? loan-matches { application-id: application-id, lender-id: lender-id })
)

(define-read-only (get-business-profile (business-owner principal))
  (map-get? business-profiles { business-owner: business-owner })
)

(define-read-only (get-lender-statistics (lender-id uint))
  (map-get? lender-statistics { lender-id: lender-id })
)

(define-read-only (calculate-match-score
  (application-id uint)
  (lender-id uint)
)
  (match (map-get? loan-applications { application-id: application-id })
    app-data
      (match (map-get? registered-lenders { lender-id: lender-id })
        lender-data
          (let (
            (amount-score (if (and
              (>= (get loan-amount app-data) (get min-loan-amount lender-data))
              (<= (get loan-amount app-data) (get max-loan-amount lender-data))
            ) u30 u0))
            (credit-score (if (>= (get credit-score app-data) (get min-credit-score lender-data)) u25 u0))
            (business-type-match (if (is-some (index-of (get specialties lender-data) (get business-type app-data))) u20 u10))
            (experience-score (if (>= (get years-in-business app-data) u2) u15 u5))
            (revenue-score (if (>= (get annual-revenue app-data) (* (get loan-amount app-data) u2)) u10 u5))
          )
            (+ amount-score credit-score business-type-match experience-score revenue-score)
          )
        u0
      )
    u0
  )
)

;; Public functions
(define-public (submit-loan-application
  (business-name (string-ascii 100))
  (business-type (string-ascii 50))
  (loan-amount uint)
  (loan-purpose (string-ascii 200))
  (credit-score uint)
  (annual-revenue uint)
  (years-in-business uint)
  (collateral-available bool)
)
  (let (
    (application-id (var-get next-application-id))
    (fee (var-get matching-fee))
  )
    ;; Validate inputs
    (asserts! (> (len business-name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len business-type) u0) ERR-INVALID-INPUT)
    (asserts! (> loan-amount u0) ERR-INVALID-INPUT)
    (asserts! (and (>= credit-score u300) (<= credit-score u850)) ERR-INVALID-INPUT)
    (asserts! (>= annual-revenue u0) ERR-INVALID-INPUT)

    ;; Transfer matching fee
    (try! (stx-transfer? fee tx-sender (as-contract tx-sender)))

    ;; Create application
    (map-set loan-applications
      { application-id: application-id }
      {
        business-owner: tx-sender,
        business-name: business-name,
        business-type: business-type,
        loan-amount: loan-amount,
        loan-purpose: loan-purpose,
        credit-score: credit-score,
        annual-revenue: annual-revenue,
        years-in-business: years-in-business,
        collateral-available: collateral-available,
        status: "pending",
        application-date: block-height
      }
    )

    ;; Update business profile
    (match (map-get? business-profiles { business-owner: tx-sender })
      existing-profile
        (map-set business-profiles
          { business-owner: tx-sender }
          (merge existing-profile {
            total-applications: (+ (get total-applications existing-profile) u1)
          })
        )
      (map-set business-profiles
        { business-owner: tx-sender }
        {
          total-applications: u1,
          successful-matches: u0,
          funded-loans: u0,
          total-funded-amount: u0,
          average-interest-rate: u0
        }
      )
    )

    ;; Increment application ID
    (var-set next-application-id (+ application-id u1))

    (ok application-id)
  )
)

(define-public (register-lender
  (lender-name (string-ascii 100))
  (lender-type (string-ascii 30))
  (min-loan-amount uint)
  (max-loan-amount uint)
  (min-credit-score uint)
  (interest-rate-min uint)
  (interest-rate-max uint)
  (specialties (list 5 (string-ascii 50)))
)
  (let (
    (lender-id (var-get next-lender-id))
  )
    ;; Validate inputs
    (asserts! (> (len lender-name) u0) ERR-INVALID-INPUT)
    (asserts! (> min-loan-amount u0) ERR-INVALID-INPUT)
    (asserts! (> max-loan-amount min-loan-amount) ERR-INVALID-INPUT)
    (asserts! (and (>= min-credit-score u300) (<= min-credit-score u850)) ERR-INVALID-INPUT)
    (asserts! (< interest-rate-min interest-rate-max) ERR-INVALID-INPUT)

    ;; Create lender record
    (map-set registered-lenders
      { lender-id: lender-id }
      {
        lender-name: lender-name,
        lender-type: lender-type,
        min-loan-amount: min-loan-amount,
        max-loan-amount: max-loan-amount,
        min-credit-score: min-credit-score,
        interest-rate-range: { min: interest-rate-min, max: interest-rate-max },
        specialties: specialties,
        active: true,
        total-loans: u0,
        success-rate: u0
      }
    )

    ;; Initialize lender statistics
    (map-set lender-statistics
      { lender-id: lender-id }
      {
        applications-reviewed: u0,
        loans-approved: u0,
        loans-funded: u0,
        total-amount-funded: u0,
        average-approval-time: u0
      }
    )

    ;; Increment lender ID
    (var-set next-lender-id (+ lender-id u1))

    (ok lender-id)
  )
)

(define-public (create-loan-match (application-id uint) (lender-id uint))
  (let (
    (application (unwrap! (map-get? loan-applications { application-id: application-id }) ERR-APPLICATION-NOT-FOUND))
    (lender (unwrap! (map-get? registered-lenders { lender-id: lender-id }) ERR-LENDER-NOT-FOUND))
    (match-score (calculate-match-score application-id lender-id))
  )
    ;; Only contract owner can create matches (automated matching system)
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    ;; Check if match already exists
    (asserts! (is-none (map-get? loan-matches { application-id: application-id, lender-id: lender-id })) ERR-ALREADY-MATCHED)

    ;; Require minimum match score
    (asserts! (>= match-score u50) ERR-INVALID-INPUT)

    ;; Create match
    (map-set loan-matches
      { application-id: application-id, lender-id: lender-id }
      {
        match-score: match-score,
        match-date: block-height,
        lender-response: none,
        terms-offered: none
      }
    )

    ;; Update application status
    (map-set loan-applications
      { application-id: application-id }
      (merge application { status: "matched" })
    )

    (ok true)
  )
)

(define-public (lender-respond-to-match
  (application-id uint)
  (lender-id uint)
  (response (string-ascii 20))
  (terms (optional { interest-rate: uint, term-months: uint, fees: uint }))
)
  (let (
    (match-data (unwrap! (map-get? loan-matches { application-id: application-id, lender-id: lender-id }) ERR-INVALID-INPUT))
    (lender (unwrap! (map-get? registered-lenders { lender-id: lender-id }) ERR-LENDER-NOT-FOUND))
  )
    ;; Only the lender can respond (simplified - in practice would need lender authentication)
    (asserts! (or
      (is-eq response "interested")
      (is-eq response "not-interested")
      (is-eq response "approved")
      (is-eq response "denied")
    ) ERR-INVALID-INPUT)

    ;; Update match with response
    (map-set loan-matches
      { application-id: application-id, lender-id: lender-id }
      (merge match-data {
        lender-response: (some response),
        terms-offered: terms
      })
    )

    ;; Update lender statistics
    (match (map-get? lender-statistics { lender-id: lender-id })
      stats
        (map-set lender-statistics
          { lender-id: lender-id }
          (merge stats {
            applications-reviewed: (+ (get applications-reviewed stats) u1),
            loans-approved: (if (is-eq response "approved")
              (+ (get loans-approved stats) u1)
              (get loans-approved stats)
            )
          })
        )
      false
    )

    (ok true)
  )
)

;; Initialize contract
(begin
  (print "Small Business Loan Facilitation Contract initialized")
)
