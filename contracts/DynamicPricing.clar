;; Dynamic Pricing Engine for Water Access System
;; Implements demand-based pricing with usage tiers and peak/off-peak rates

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INVALID_VALVE (err u201))
(define-constant ERR_INVALID_PARAMS (err u202))
(define-constant ERR_TIER_EXISTS (err u203))
(define-constant ERR_TIER_NOT_FOUND (err u204))

;; Peak hours: blocks 6000-8400 (approx 10 hours daily)
(define-constant PEAK_START_BLOCK u6000)
(define-constant PEAK_END_BLOCK u8400)
(define-constant BLOCKS_PER_DAY u14400)

;; Pricing multipliers (percentages as whole numbers)
(define-constant PEAK_MULTIPLIER u150) ;; 150% of base price
(define-constant OFF_PEAK_MULTIPLIER u80) ;; 80% of base price
(define-constant HIGH_DEMAND_THRESHOLD u5) ;; 5+ active sessions = high demand
(define-constant DEMAND_SURGE_MULTIPLIER u125) ;; 125% during high demand

;; Usage tier thresholds (in total minutes)
(define-data-var bronze-tier-min uint u0)
(define-data-var silver-tier-min uint u1000)
(define-data-var gold-tier-min uint u5000)
(define-data-var platinum-tier-min uint u15000)

;; Valve pricing data
(define-map valve-pricing uint {
    base-cost: uint,
    current-active-sessions: uint,
    total-daily-usage: uint,
    last-reset-day: uint,
    dynamic-enabled: bool
})

;; User usage tracking for tiers
(define-map user-usage-stats principal {
    total-minutes: uint,
    current-tier: (string-ascii 20),
    tier-discount: uint, ;; Percentage discount
    last-activity: uint
})

;; Pricing tiers configuration
(define-map pricing-tiers (string-ascii 20) {
    min-usage: uint,
    discount-rate: uint, ;; Percentage discount (0-50)
    max-session-duration: uint,
    priority-access: bool
})

;; Valve demand history for analytics
(define-map valve-demand-history uint (list 24 {
    hour-block: uint,
    usage-count: uint,
    avg-cost: uint
}))

;; Initialize pricing tiers
(map-set pricing-tiers "Bronze" {
    min-usage: u0,
    discount-rate: u0,
    max-session-duration: u60,
    priority-access: false
})

(map-set pricing-tiers "Silver" {
    min-usage: u1000,
    discount-rate: u5,
    max-session-duration: u120,
    priority-access: false
})

(map-set pricing-tiers "Gold" {
    min-usage: u5000,
    discount-rate: u12,
    max-session-duration: u240,
    priority-access: true
})

(map-set pricing-tiers "Platinum" {
    min-usage: u15000,
    discount-rate: u20,
    max-session-duration: u480,
    priority-access: true
})

;; Enable dynamic pricing for a valve
(define-public (enable-dynamic-pricing (valve-id uint) (base-cost uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> base-cost u0) ERR_INVALID_PARAMS)
        (map-set valve-pricing valve-id {
            base-cost: base-cost,
            current-active-sessions: u0,
            total-daily-usage: u0,
            last-reset-day: (get-current-day),
            dynamic-enabled: true
        })
        (ok true)
    )
)

;; Calculate dynamic price based on current conditions
(define-read-only (calculate-dynamic-price (valve-id uint) (user principal) (duration uint))
    (match (map-get? valve-pricing valve-id)
        pricing-data (if (get dynamic-enabled pricing-data)
            (let (
                (base-cost (get base-cost pricing-data))
                (time-multiplier (get-time-multiplier))
                (demand-multiplier (get-demand-multiplier valve-id))
                (user-stats (get-user-stats user))
                (tier-discount (get tier-discount user-stats))
                (raw-cost (* (* base-cost duration) time-multiplier))
                (demand-adjusted-cost (* raw-cost demand-multiplier))
                (final-cost (- demand-adjusted-cost (/ (* demand-adjusted-cost tier-discount) u100)))
            )
                (/ final-cost u10000) ;; Normalize from percentage calculations
            )
            (* (get base-cost pricing-data) duration)
        )
        u0
    )
)

;; Get current time-based multiplier
(define-read-only (get-time-multiplier)
    (let ((current-block-in-day (mod stacks-block-height BLOCKS_PER_DAY)))
        (if (and (>= current-block-in-day PEAK_START_BLOCK) (<= current-block-in-day PEAK_END_BLOCK))
            PEAK_MULTIPLIER
            OFF_PEAK_MULTIPLIER
        )
    )
)

;; Get demand-based multiplier for a valve
(define-read-only (get-demand-multiplier (valve-id uint))
    (match (map-get? valve-pricing valve-id)
        pricing-data (if (>= (get current-active-sessions pricing-data) HIGH_DEMAND_THRESHOLD)
            DEMAND_SURGE_MULTIPLIER
            u100
        )
        u100
    )
)

;; Update valve session count (called when valve opens/closes)
(define-public (update-valve-session-count (valve-id uint) (increment bool))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (match (map-get? valve-pricing valve-id)
            pricing-data (let (
                (current-sessions (get current-active-sessions pricing-data))
                (new-count (if increment (+ current-sessions u1) (- current-sessions u1)))
            )
                (map-set valve-pricing valve-id (merge pricing-data {
                    current-active-sessions: new-count,
                    total-daily-usage: (+ (get total-daily-usage pricing-data) u1)
                }))
                (ok new-count)
            )
            ERR_INVALID_VALVE
        )
    )
)

;; Update user usage statistics
(define-public (update-user-usage (user principal) (minutes uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (let (
            (current-stats (get-user-stats user))
            (new-total (+ (get total-minutes current-stats) minutes))
            (new-tier (calculate-user-tier new-total))
        )
            (map-set user-usage-stats user {
                total-minutes: new-total,
                current-tier: new-tier,
                tier-discount: (get-tier-discount-rate new-tier),
                last-activity: stacks-block-height
            })
            (ok new-tier)
        )
    )
)

;; Calculate user tier based on usage
(define-read-only (calculate-user-tier (total-minutes uint))
    (if (>= total-minutes (var-get platinum-tier-min))
        "Platinum"
        (if (>= total-minutes (var-get gold-tier-min))
            "Gold"
            (if (>= total-minutes (var-get silver-tier-min))
                "Silver"
                "Bronze"
            )
        )
    )
)

;; Get user statistics with defaults
(define-read-only (get-user-stats (user principal))
    (default-to {
        total-minutes: u0,
        current-tier: "Bronze",
        tier-discount: u0,
        last-activity: u0
    } (map-get? user-usage-stats user))
)

;; Get tier discount rate
(define-read-only (get-tier-discount-rate (tier (string-ascii 20)))
    (match (map-get? pricing-tiers tier)
        tier-data (get discount-rate tier-data)
        u0
    )
)

;; Get current day (simplified)
(define-read-only (get-current-day)
    (/ stacks-block-height BLOCKS_PER_DAY)
)

;; Reset daily usage counters
(define-public (reset-daily-counters (valve-id uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (match (map-get? valve-pricing valve-id)
            pricing-data (let ((current-day (get-current-day)))
                (if (> current-day (get last-reset-day pricing-data))
                    (begin
                        (map-set valve-pricing valve-id (merge pricing-data {
                            total-daily-usage: u0,
                            last-reset-day: current-day
                        }))
                        (ok true)
                    )
                    (ok false)
                )
            )
            ERR_INVALID_VALVE
        )
    )
)

;; Update tier requirements
(define-public (update-tier-requirements (tier (string-ascii 20)) (min-usage uint) (discount-rate uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= discount-rate u50) ERR_INVALID_PARAMS) ;; Max 50% discount
        (match (map-get? pricing-tiers tier)
            tier-data (begin
                (map-set pricing-tiers tier (merge tier-data {
                    min-usage: min-usage,
                    discount-rate: discount-rate
                }))
                (ok true)
            )
            ERR_TIER_NOT_FOUND
        )
    )
)

;; Get valve pricing information
(define-read-only (get-valve-pricing-info (valve-id uint))
    (map-get? valve-pricing valve-id)
)

;; Get tier information
(define-read-only (get-tier-info (tier (string-ascii 20)))
    (map-get? pricing-tiers tier)
)

;; Check if user qualifies for priority access
(define-read-only (has-priority-access (user principal))
    (let ((user-tier (get current-tier (get-user-stats user))))
        (match (map-get? pricing-tiers user-tier)
            tier-data (get priority-access tier-data)
            false
        )
    )
)

;; Get pricing analytics for a valve
(define-read-only (get-valve-analytics (valve-id uint))
    (match (map-get? valve-pricing valve-id)
        pricing-data (some {
            base-cost: (get base-cost pricing-data),
            current-active-sessions: (get current-active-sessions pricing-data),
            daily-usage: (get total-daily-usage pricing-data),
            current-time-multiplier: (get-time-multiplier),
            demand-multiplier: (get-demand-multiplier valve-id),
            is-peak-time: (is-peak-time),
            is-high-demand: (>= (get current-active-sessions pricing-data) HIGH_DEMAND_THRESHOLD)
        })
        none
    )
)

;; Check if current time is peak hours
(define-read-only (is-peak-time)
    (let ((current-block-in-day (mod stacks-block-height BLOCKS_PER_DAY)))
        (and (>= current-block-in-day PEAK_START_BLOCK) (<= current-block-in-day PEAK_END_BLOCK))
    )
)

;; Get user tier progress
(define-read-only (get-user-tier-progress (user principal))
    (let (
        (user-stats (get-user-stats user))
        (current-minutes (get total-minutes user-stats))
        (current-tier (get current-tier user-stats))
    )
        {
            current-tier: current-tier,
            current-usage: current-minutes,
            next-tier-threshold: (get-next-tier-threshold current-tier),
            progress-to-next: (calculate-tier-progress current-minutes current-tier),
            current-discount: (get tier-discount user-stats)
        }
    )
)

;; Get next tier threshold
(define-read-only (get-next-tier-threshold (current-tier (string-ascii 20)))
    (if (is-eq current-tier "Bronze")
        (var-get silver-tier-min)
        (if (is-eq current-tier "Silver")
            (var-get gold-tier-min)
            (if (is-eq current-tier "Gold")
                (var-get platinum-tier-min)
                u0 ;; Already at top tier
            )
        )
    )
)

;; Calculate progress percentage to next tier
(define-read-only (calculate-tier-progress (current-usage uint) (current-tier (string-ascii 20)))
    (let ((next-threshold (get-next-tier-threshold current-tier)))
        (if (> next-threshold u0)
            (/ (* (- current-usage (get-tier-min-usage current-tier)) u100) 
               (- next-threshold (get-tier-min-usage current-tier)))
            u100 ;; 100% if at top tier
        )
    )
)

;; Get minimum usage for current tier
(define-read-only (get-tier-min-usage (tier (string-ascii 20)))
    (match (map-get? pricing-tiers tier)
        tier-data (get min-usage tier-data)
        u0
    )
)

;; Toggle dynamic pricing for a valve
(define-public (toggle-dynamic-pricing (valve-id uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (match (map-get? valve-pricing valve-id)
            pricing-data (begin
                (map-set valve-pricing valve-id (merge pricing-data {
                    dynamic-enabled: (not (get dynamic-enabled pricing-data))
                }))
                (ok (not (get dynamic-enabled pricing-data)))
            )
            ERR_INVALID_VALVE
        )
    )
)
