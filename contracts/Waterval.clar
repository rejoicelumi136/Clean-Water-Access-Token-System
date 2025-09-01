(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_VALVE_NOT_FOUND (err u102))
(define-constant ERR_VALVE_ALREADY_EXISTS (err u103))
(define-constant ERR_VALVE_INACTIVE (err u104))
(define-constant ERR_INVALID_AMOUNT (err u105))
(define-constant ERR_VALVE_ALREADY_OPEN (err u106))
(define-constant ERR_VALVE_NOT_OPEN (err u107))
(define-constant ERR_INVALID_DURATION (err u108))

(define-data-var total-supply uint u0)
(define-data-var next-valve-id uint u1)

(define-map user-balances principal uint)
(define-map valve-registry uint {
    owner: principal,
    location: (string-ascii 100),
    cost-per-minute: uint,
    active: bool,
    total-usage: uint
})
(define-map valve-sessions uint {
    user: principal,
    valve-id: uint,
    start-block: uint,
    duration-minutes: uint,
    cost-paid: uint,
    active: bool
})
(define-map user-valve-history principal (list 50 uint))
(define-map valve-access-log uint (list 100 {user: principal, timestamp: uint, duration: uint}))

(define-read-only (get-balance (user principal))
    (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-valve-info (valve-id uint))
    (map-get? valve-registry valve-id)
)

(define-read-only (get-session-info (session-id uint))
    (map-get? valve-sessions session-id)
)

(define-read-only (get-user-history (user principal))
    (default-to (list) (map-get? user-valve-history user))
)

(define-read-only (get-valve-access-log (valve-id uint))
    (default-to (list) (map-get? valve-access-log valve-id))
)

(define-read-only (get-total-supply)
    (var-get total-supply)
)

(define-read-only (calculate-session-cost (valve-id uint) (duration-minutes uint))
    (match (map-get? valve-registry valve-id)
        valve-data (* (get cost-per-minute valve-data) duration-minutes)
        u0
    )
)

(define-public (mint-tokens (recipient principal) (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (let ((current-balance (get-balance recipient)))
            (map-set user-balances recipient (+ current-balance amount))
            (var-set total-supply (+ (var-get total-supply) amount))
            (ok amount)
        )
    )
)

(define-public (register-valve (location (string-ascii 100)) (cost-per-minute uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> cost-per-minute u0) ERR_INVALID_AMOUNT)
        (let ((valve-id (var-get next-valve-id)))
            (map-set valve-registry valve-id {
                owner: tx-sender,
                location: location,
                cost-per-minute: cost-per-minute,
                active: true,
                total-usage: u0
            })
            (var-set next-valve-id (+ valve-id u1))
            (ok valve-id)
        )
    )
)

(define-public (update-valve-cost (valve-id uint) (new-cost uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (> new-cost u0) ERR_INVALID_AMOUNT)
        (match (map-get? valve-registry valve-id)
            valve-data (begin
                (map-set valve-registry valve-id (merge valve-data {cost-per-minute: new-cost}))
                (ok true)
            )
            ERR_VALVE_NOT_FOUND
        )
    )
)

(define-public (toggle-valve-status (valve-id uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (match (map-get? valve-registry valve-id)
            valve-data (begin
                (map-set valve-registry valve-id (merge valve-data {active: (not (get active valve-data))}))
                (ok (not (get active valve-data)))
            )
            ERR_VALVE_NOT_FOUND
        )
    )
)

(define-public (open-valve (valve-id uint) (duration-minutes uint))
    (let (
        (user-balance (get-balance tx-sender))
        (session-cost (calculate-session-cost valve-id duration-minutes))
        (session-id (var-get next-valve-id))
    )
        (asserts! (> duration-minutes u0) ERR_INVALID_DURATION)
        (asserts! (<= duration-minutes u1440) ERR_INVALID_DURATION)
        (match (map-get? valve-registry valve-id)
            valve-data (begin
                (asserts! (get active valve-data) ERR_VALVE_INACTIVE)
                (asserts! (>= user-balance session-cost) ERR_INSUFFICIENT_BALANCE)
                (map-set user-balances tx-sender (- user-balance session-cost))
                (map-set valve-sessions session-id {
                    user: tx-sender,
                    valve-id: valve-id,
                    start-block: stacks-block-height,
                    duration-minutes: duration-minutes,
                    cost-paid: session-cost,
                    active: true
                })
                (map-set valve-registry valve-id (merge valve-data {
                    total-usage: (+ (get total-usage valve-data) duration-minutes)
                }))
                (let ((current-history (get-user-history tx-sender)))
                    (map-set user-valve-history tx-sender 
                        (unwrap! (as-max-len? (append current-history session-id) u50) ERR_INVALID_AMOUNT))
                )
                (let ((current-log (get-valve-access-log valve-id)))
                    (map-set valve-access-log valve-id
                        (unwrap! (as-max-len? (append current-log {
                            user: tx-sender,
                            timestamp: stacks-block-height,
                            duration: duration-minutes
                        }) u100) ERR_INVALID_AMOUNT))
                )
                (ok session-id)
            )
            ERR_VALVE_NOT_FOUND
        )
    )
)

(define-public (close-valve (session-id uint))
    (match (map-get? valve-sessions session-id)
        session-data (begin
            (asserts! (is-eq (get user session-data) tx-sender) ERR_UNAUTHORIZED)
            (asserts! (get active session-data) ERR_VALVE_NOT_OPEN)
            (map-set valve-sessions session-id (merge session-data {active: false}))
            (ok true)
        )
        ERR_VALVE_NOT_FOUND
    )
)

(define-public (transfer-tokens (recipient principal) (amount uint))
    (let ((sender-balance (get-balance tx-sender)))
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
        (let ((recipient-balance (get-balance recipient)))
            (map-set user-balances tx-sender (- sender-balance amount))
            (map-set user-balances recipient (+ recipient-balance amount))
            (ok amount)
        )
    )
)

(define-public (emergency-close-all-valves)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok true)
    )
)

(define-read-only (get-valve-status (valve-id uint))
    (match (map-get? valve-registry valve-id)
        valve-data (some (get active valve-data))
        none
    )
)

(define-read-only (get-active-sessions-for-user (user principal))
    (filter is-session-active (get-user-history user))
)

(define-private (is-session-active (session-id uint))
    (match (map-get? valve-sessions session-id)
        session-data (get active session-data)
        false
    )
)

(define-read-only (check-session-expired (session-id uint))
    (match (map-get? valve-sessions session-id)
        session-data (let (
            (current-block stacks-block-height)
            (start-block (get start-block session-data))
            (duration-blocks (* (get duration-minutes session-data) u10))
        )
            (>= (- current-block start-block) duration-blocks)
        )
        true
    )
)

(define-public (claim-expired-session-refund (session-id uint))
    (match (map-get? valve-sessions session-id)
        session-data (begin
            (asserts! (is-eq (get user session-data) tx-sender) ERR_UNAUTHORIZED)
            (asserts! (check-session-expired session-id) ERR_VALVE_ALREADY_OPEN)
            (let ((refund-amount (/ (get cost-paid session-data) u2)))
                (map-set user-balances tx-sender (+ (get-balance tx-sender) refund-amount))
                (ok refund-amount)
            )
        )
        ERR_VALVE_NOT_FOUND
    )
)

(define-read-only (get-contract-stats)
    {
        total-supply: (var-get total-supply),
        total-valves: (- (var-get next-valve-id) u1),
        contract-owner: CONTRACT_OWNER
    }
)
