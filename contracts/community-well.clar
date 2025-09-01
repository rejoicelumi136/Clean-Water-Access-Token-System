;; Community Water Well - Collective Funding for Premium Water Access
;; Enables communities to pool resources for shared water infrastructure

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u400))
(define-constant ERR_CAMPAIGN_NOT_FOUND (err u401))
(define-constant ERR_CAMPAIGN_ENDED (err u402))
(define-constant ERR_CAMPAIGN_NOT_FUNDED (err u403))
(define-constant ERR_ALREADY_CONTRIBUTED (err u404))
(define-constant ERR_INSUFFICIENT_TOKENS (err u405))
(define-constant ERR_INVALID_AMOUNT (err u406))
(define-constant ERR_NOT_CONTRIBUTOR (err u407))
(define-constant ERR_WELL_INACTIVE (err u408))

;; Contract owner (admin)
(define-constant CONTRACT_OWNER tx-sender)

;; Campaign status constants
(define-constant STATUS_ACTIVE "active")
(define-constant STATUS_FUNDED "funded")
(define-constant STATUS_EXPIRED "expired")

;; Well access data
(define-map community-wells
  { well-id: uint }
  {
    name: (string-ascii 100),
    location: (string-ascii 150),
    target-amount: uint,
    current-funding: uint,
    contributors-count: uint,
    funding-deadline: uint,
    access-duration: uint, ;; Minutes of access per contribution tier
    status: (string-ascii 20),
    created-block: uint,
    min-contribution: uint
  })

;; Track individual contributions to wells
(define-map well-contributions
  { well-id: uint, contributor: principal }
  {
    amount-contributed: uint,
    access-tier: (string-ascii 20), ;; "basic", "standard", "premium"
    access-minutes-remaining: uint,
    contribution-date: uint,
    last-access: (optional uint)
  })

;; Community contributor list for each well
(define-map well-contributors
  { well-id: uint }
  { contributors: (list 200 principal) })

;; Access tier definitions
(define-map access-tiers
  { tier: (string-ascii 20) }
  {
    min-contribution-pct: uint, ;; Percentage of target amount
    access-minutes: uint,
    priority-level: uint, ;; 1=highest priority
    description: (string-ascii 100)
  })

;; Usage tracking for community wells
(define-map well-usage-log
  { well-id: uint, session-id: uint }
  {
    user: principal,
    start-block: uint,
    duration-minutes: uint,
    access-tier: (string-ascii 20)
  })

;; Track data variables
(define-data-var next-well-id uint u1)
(define-data-var next-session-id uint u1)
(define-data-var total-community-funding uint u0)

;; Initialize access tier definitions
(map-set access-tiers { tier: "basic" } {
  min-contribution-pct: u5,   ;; 5% of target
  access-minutes: u30,
  priority-level: u3,
  description: "Basic access - 30 minutes per funding cycle"
})

(map-set access-tiers { tier: "standard" } {
  min-contribution-pct: u15,  ;; 15% of target
  access-minutes: u90,
  priority-level: u2,
  description: "Standard access - 90 minutes with medium priority"
})

(map-set access-tiers { tier: "premium" } {
  min-contribution-pct: u30,  ;; 30% of target
  access-minutes: u180,
  priority-level: u1,
  description: "Premium access - 180 minutes with highest priority"
})

;; Create a new community well funding campaign
(define-public (create-community-well (name (string-ascii 100)) (location (string-ascii 150)) (target-amount uint) (funding-duration uint) (min-contribution uint))
  (let (
    (well-id (var-get next-well-id))
    (deadline (+ stacks-block-height funding-duration))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> target-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> funding-duration u0) ERR_INVALID_AMOUNT)
    
    ;; Create well entry
    (map-set community-wells
      { well-id: well-id }
      {
        name: name,
        location: location,
        target-amount: target-amount,
        current-funding: u0,
        contributors-count: u0,
        funding-deadline: deadline,
        access-duration: u1440, ;; 24 hours default
        status: STATUS_ACTIVE,
        created-block: stacks-block-height,
        min-contribution: min-contribution
      })
    
    ;; Initialize empty contributor list
    (map-set well-contributors
      { well-id: well-id }
      { contributors: (list) })
    
    ;; Update next ID
    (var-set next-well-id (+ well-id u1))
    (ok well-id)))

;; Contribute tokens to a community well campaign
(define-public (contribute-to-well (well-id uint) (amount uint))
  (let (
    (well (unwrap! (map-get? community-wells { well-id: well-id }) ERR_CAMPAIGN_NOT_FOUND))
    (user-balance (contract-call? .Waterval get-balance tx-sender))
    (existing-contribution (map-get? well-contributions { well-id: well-id, contributor: tx-sender }))
  )
    ;; Validate contribution
    (asserts! (is-eq (get status well) STATUS_ACTIVE) ERR_CAMPAIGN_ENDED)
    (asserts! (<= stacks-block-height (get funding-deadline well)) ERR_CAMPAIGN_ENDED)
    (asserts! (>= user-balance amount) ERR_INSUFFICIENT_TOKENS)
    (asserts! (>= amount (get min-contribution well)) ERR_INVALID_AMOUNT)
    (asserts! (is-none existing-contribution) ERR_ALREADY_CONTRIBUTED)
    
    ;; Transfer tokens to contract
    (try! (contract-call? .Waterval transfer-tokens (as-contract tx-sender) amount))
    
    ;; Calculate access tier based on contribution
    (let (
      (contribution-pct (/ (* amount u100) (get target-amount well)))
      (access-tier (calculate-access-tier contribution-pct))
      (tier-data (unwrap-panic (map-get? access-tiers { tier: access-tier })))
    )
      ;; Record contribution
      (map-set well-contributions
        { well-id: well-id, contributor: tx-sender }
        {
          amount-contributed: amount,
          access-tier: access-tier,
          access-minutes-remaining: (get access-minutes tier-data),
          contribution-date: stacks-block-height,
          last-access: none
        })
      
      ;; Add to contributor list
      (try! (add-contributor-to-list well-id tx-sender))
      
      ;; Update well funding status
      (let (
        (new-funding (+ (get current-funding well) amount))
        (new-status (if (>= new-funding (get target-amount well)) STATUS_FUNDED STATUS_ACTIVE))
      )
        (map-set community-wells
          { well-id: well-id }
          (merge well {
            current-funding: new-funding,
            contributors-count: (+ (get contributors-count well) u1),
            status: new-status
          }))
        
        ;; Update total community funding
        (var-set total-community-funding (+ (var-get total-community-funding) amount))
        (ok access-tier)))))

;; Access community well water (for contributors only)
(define-public (access-community-well (well-id uint) (duration-minutes uint))
  (let (
    (well (unwrap! (map-get? community-wells { well-id: well-id }) ERR_CAMPAIGN_NOT_FOUND))
    (contribution (unwrap! (map-get? well-contributions { well-id: well-id, contributor: tx-sender }) ERR_NOT_CONTRIBUTOR))
    (session-id (var-get next-session-id))
  )
    ;; Validate access
    (asserts! (is-eq (get status well) STATUS_FUNDED) ERR_CAMPAIGN_NOT_FUNDED)
    (asserts! (> (get access-minutes-remaining contribution) u0) ERR_INSUFFICIENT_TOKENS)
    (asserts! (<= duration-minutes (get access-minutes-remaining contribution)) ERR_INVALID_AMOUNT)
    (asserts! (> duration-minutes u0) ERR_INVALID_AMOUNT)
    
    ;; Record usage session
    (map-set well-usage-log
      { well-id: well-id, session-id: session-id }
      {
        user: tx-sender,
        start-block: stacks-block-height,
        duration-minutes: duration-minutes,
        access-tier: (get access-tier contribution)
      })
    
    ;; Update contribution access remaining
    (map-set well-contributions
      { well-id: well-id, contributor: tx-sender }
      (merge contribution {
        access-minutes-remaining: (- (get access-minutes-remaining contribution) duration-minutes),
        last-access: (some stacks-block-height)
      }))
    
    ;; Update session counter
    (var-set next-session-id (+ session-id u1))
    (ok session-id)))

;; Helper function to calculate access tier based on contribution percentage
(define-private (calculate-access-tier (contribution-pct uint))
  (if (>= contribution-pct u30)
    "premium"
    (if (>= contribution-pct u15)
      "standard"
      "basic")))

;; Add contributor to well's contributor list
(define-private (add-contributor-to-list (well-id uint) (contributor principal))
  (let (
    (current-list (default-to { contributors: (list) }
                    (map-get? well-contributors { well-id: well-id })))
  )
    (let ((updated-list (unwrap! (as-max-len? (append (get contributors current-list) contributor) u200) ERR_INVALID_AMOUNT)))
      (map-set well-contributors
        { well-id: well-id }
        { contributors: updated-list })
      (ok true))))

;; Check if user is contributor to specific well
(define-read-only (is-contributor (well-id uint) (user principal))
  (is-some (map-get? well-contributions { well-id: well-id, contributor: user })))

;; Get community well details
(define-read-only (get-well-details (well-id uint))
  (map-get? community-wells { well-id: well-id }))

;; Get user's contribution to specific well
(define-read-only (get-user-contribution (well-id uint) (user principal))
  (map-get? well-contributions { well-id: well-id, contributor: user }))

;; Get well contributors list
(define-read-only (get-well-contributors (well-id uint))
  (map-get? well-contributors { well-id: well-id }))

;; Get access tier information
(define-read-only (get-tier-info (tier (string-ascii 20)))
  (map-get? access-tiers { tier: tier }))

;; Get well funding progress
(define-read-only (get-funding-progress (well-id uint))
  (let ((well (map-get? community-wells { well-id: well-id })))
    (match well
      w {
        well-id: well-id,
        current-funding: (get current-funding w),
        target-amount: (get target-amount w),
        progress-pct: (if (> (get target-amount w) u0)
                        (/ (* (get current-funding w) u100) (get target-amount w))
                        u0),
        contributors: (get contributors-count w),
        status: (get status w),
        time-remaining: (if (> (get funding-deadline w) stacks-block-height)
                          (- (get funding-deadline w) stacks-block-height)
                          u0)
      }
      { well-id: u0, current-funding: u0, target-amount: u0, progress-pct: u0, contributors: u0, status: "not-found", time-remaining: u0 })))

;; Get user's access summary for all wells
(define-read-only (get-user-access-summary (user principal))
  {
    total-contributions: u0, ;; Would implement calculation
    active-wells: u0,        ;; Would implement calculation
    total-access-minutes: u0  ;; Would implement calculation
  })

;; Get well usage history for a specific session
(define-read-only (get-usage-session (well-id uint) (session-id uint))
  (map-get? well-usage-log { well-id: well-id, session-id: session-id }))

;; Check if well funding campaign is active
(define-read-only (is-well-active (well-id uint))
  (let ((well (map-get? community-wells { well-id: well-id })))
    (match well
      w (and (is-eq (get status w) STATUS_ACTIVE)
             (<= stacks-block-height (get funding-deadline w)))
      false)))

;; Get total wells created
(define-read-only (get-total-wells)
  (- (var-get next-well-id) u1))

;; Get community funding statistics
(define-read-only (get-community-stats)
  {
    total-wells: (- (var-get next-well-id) u1),
    total-funding: (var-get total-community-funding),
    total-sessions: (- (var-get next-session-id) u1)
  })

;; Admin function to close expired campaigns
(define-public (close-expired-campaign (well-id uint))
  (let ((well (unwrap! (map-get? community-wells { well-id: well-id }) ERR_CAMPAIGN_NOT_FOUND)))
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> stacks-block-height (get funding-deadline well)) ERR_CAMPAIGN_ENDED)
    (asserts! (is-eq (get status well) STATUS_ACTIVE) ERR_CAMPAIGN_ENDED)
    
    ;; Update status to expired
    (map-set community-wells
      { well-id: well-id }
      (merge well { status: STATUS_EXPIRED }))
    (ok true)))

;; Get all available access tiers
(define-read-only (get-all-tiers)
  {
    basic: "5% contribution - 30 min access",
    standard: "15% contribution - 90 min access", 
    premium: "30% contribution - 180 min priority access"
  })
