;; Decentralized Protocol Governance Engine
;; A token-weighted on-chain governance system enabling participants to propose,
;; vote on, and execute changes to named protocol parameters. Supports voting
;; power delegation, quorum enforcement, and tamper-proof parameter execution.

(define-constant governance-contract-owner tx-sender)

;; Authorization and access control errors
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-PROPOSAL-RECORD-NOT-FOUND (err u101))
(define-constant ERR-VOTING-WINDOW-ALREADY-CLOSED (err u102))
(define-constant ERR-PROPOSAL-ALREADY-EXECUTED (err u103))
(define-constant ERR-DUPLICATE-BALLOT-DETECTED (err u104))
(define-constant ERR-QUORUM-THRESHOLD-NOT-MET (err u105))
(define-constant ERR-MALFORMED-PROPOSAL-CONTENT (err u106))
(define-constant ERR-VOTING-WINDOW-STILL-OPEN (err u107))
(define-constant ERR-MALFORMED-PARAMETER-INPUT (err u108))
(define-constant ERR-INSUFFICIENT-VOTER-POWER (err u109))
(define-constant ERR-INVALID-VOTING-WINDOW-DURATION (err u110))
(define-constant ERR-INVALID-QUORUM-PERCENTAGE (err u111))

;; Total number of proposals ever submitted to this governance system
(define-data-var total-proposals-submitted uint u0)

;; Number of blocks that define a proposal's open voting window (~10 days)
(define-data-var active-voting-window-in-blocks uint u1440)

;; Minimum participation percentage required for a valid proposal outcome
(define-data-var minimum-quorum-percentage uint u51)

;; Minimum token balance a participant must hold to submit a proposal
(define-data-var minimum-proposal-token-requirement uint u100)

;; All governance proposals keyed by sequential proposal ID
(define-map governance-proposals
    uint
    {
        proposer-address: principal,
        proposal-title: (string-ascii 256),
        proposal-description: (string-utf8 1024),
        target-parameter-name: (string-ascii 64),
        target-parameter-value: (string-ascii 256),
        voting-start-block: uint,
        voting-end-block: uint,
        accumulated-votes-for: uint,
        accumulated-votes-against: uint,
        has-been-executed: bool,
        did-proposal-pass: bool
    }
)

;; Each participant's ballot and applied weight per proposal
(define-map voter-ballot-registry
    { proposal-id: uint, voter-address: principal }
    { voted-in-favor: bool, voting-weight-applied: uint }
)

;; Raw governance token balance registered per participant
(define-map participant-voting-power principal uint)

;; Active delegation records mapping delegators to their chosen delegates
(define-map active-voting-delegations
    principal
    { designated-delegate: principal, delegated-token-amount: uint }
)

;; On-chain registry of all protocol parameters updated through passed proposals
(define-map protocol-parameter-registry
    (string-ascii 64)
    (string-ascii 256)
)

;; Returns the full data record for a governance proposal by its ID
(define-read-only (get-governance-proposal (proposal-id uint))
    (map-get? governance-proposals proposal-id)
)

;; Returns the recorded ballot for a given voter on a specific proposal
(define-read-only (get-voter-ballot (proposal-id uint) (voter-address principal))
    (map-get? voter-ballot-registry { proposal-id: proposal-id, voter-address: voter-address })
)

;; Returns the raw registered voting power for a participant (defaults to zero)
(define-read-only (get-participant-voting-power (account-address principal))
    (default-to u0 (map-get? participant-voting-power account-address))
)

;; Returns the active delegation record for a given delegator, if one exists
(define-read-only (get-active-delegation (delegator-address principal))
    (map-get? active-voting-delegations delegator-address)
)

;; Returns the current value of a named protocol parameter, if one has been set
(define-read-only (get-protocol-parameter (parameter-name (string-ascii 64)))
    (map-get? protocol-parameter-registry parameter-name)
)

(define-read-only (get-total-proposals-submitted)
    (ok (var-get total-proposals-submitted))
)

(define-read-only (get-active-voting-window-duration)
    (ok (var-get active-voting-window-in-blocks))
)

(define-read-only (get-minimum-quorum-percentage)
    (ok (var-get minimum-quorum-percentage))
)

(define-read-only (get-minimum-proposal-token-requirement)
    (ok (var-get minimum-proposal-token-requirement))
)

;; Returns a structured snapshot of the current state and voting outcome of a proposal
(define-read-only (get-proposal-voting-snapshot (proposal-id uint))
    (let
        (
            (proposal-data (unwrap! (get-governance-proposal proposal-id) ERR-PROPOSAL-RECORD-NOT-FOUND))
            (combined-vote-total (+ (get accumulated-votes-for proposal-data) (get accumulated-votes-against proposal-data)))
            (required-quorum-pct (var-get minimum-quorum-percentage))
            (current-chain-height stacks-block-height)
        )
        (ok {
            proposal-id: proposal-id,
            combined-vote-total: combined-vote-total,
            votes-in-favor: (get accumulated-votes-for proposal-data),
            votes-against: (get accumulated-votes-against proposal-data),
            voting-window-is-open: (and
                (>= current-chain-height (get voting-start-block proposal-data))
                (<= current-chain-height (get voting-end-block proposal-data))
            ),
            quorum-requirement-satisfied: (>= (* combined-vote-total u100) required-quorum-pct),
            currently-passing-majority: (> (get accumulated-votes-for proposal-data) (get accumulated-votes-against proposal-data)),
            execution-finalized: (get has-been-executed proposal-data)
        })
    )
)

;; Returns a voter's net available power after subtracting any delegated amounts
(define-read-only (get-net-available-voting-power (voter-address principal))
    (let
        (
            (raw-voting-power (get-participant-voting-power voter-address))
            (delegation-record (get-active-delegation voter-address))
        )
        (match delegation-record
            active-delegation (- raw-voting-power (get delegated-token-amount active-delegation))
            raw-voting-power
        )
    )
)

;; Returns true if a proposal's voting window is currently open and not yet executed
(define-private (is-voting-window-currently-open (proposal-id uint))
    (match (get-governance-proposal proposal-id)
        proposal-data
            (and
                (>= stacks-block-height (get voting-start-block proposal-data))
                (<= stacks-block-height (get voting-end-block proposal-data))
                (not (get has-been-executed proposal-data))
            )
        false
    )
)

;; Returns true if a proposal's voting window has fully concluded
(define-private (has-voting-window-concluded (proposal-id uint))
    (match (get-governance-proposal proposal-id)
        proposal-data (> stacks-block-height (get voting-end-block proposal-data))
        false
    )
)

;; Validates that a parameter name is non-empty and within the allowed length
(define-private (is-valid-parameter-name (parameter-name (string-ascii 64)))
    (and
        (> (len parameter-name) u0)
        (<= (len parameter-name) u64)
    )
)

;; Validates that a parameter value is non-empty and within the allowed length
(define-private (is-valid-parameter-value (parameter-value (string-ascii 256)))
    (and
        (> (len parameter-value) u0)
        (<= (len parameter-value) u256)
    )
)

;; Validates that a proposal title is non-empty and within the allowed length
(define-private (is-valid-proposal-title (proposal-title (string-ascii 256)))
    (and
        (> (len proposal-title) u0)
        (<= (len proposal-title) u256)
    )
)

;; Validates that a proposal description is non-empty and within the allowed length
(define-private (is-valid-proposal-description (proposal-description (string-utf8 1024)))
    (and
        (> (len proposal-description) u0)
        (<= (len proposal-description) u1024)
    )
)

;; Registers the caller's voting power in the governance system
(define-public (register-participant-voting-power (token-amount uint))
    (begin
        (asserts! (> token-amount u0) ERR-INSUFFICIENT-VOTER-POWER)
        (ok (map-set participant-voting-power tx-sender token-amount))
    )
)

;; Delegates a specified portion of the caller's voting power to another participant
(define-public (delegate-voting-power-to-participant (delegate-address principal) (token-amount uint))
    (let
        (
            (delegator-total-power (get-participant-voting-power tx-sender))
        )
        (asserts! (> token-amount u0) ERR-INSUFFICIENT-VOTER-POWER)
        (asserts! (<= token-amount delegator-total-power) ERR-QUORUM-THRESHOLD-NOT-MET)
        (asserts! (not (is-eq tx-sender delegate-address)) ERR-MALFORMED-PARAMETER-INPUT)
        (ok (map-set active-voting-delegations tx-sender {
            designated-delegate: delegate-address,
            delegated-token-amount: token-amount
        }))
    )
)

;; Removes any active delegation the caller has previously set
(define-public (revoke-active-delegation)
    (ok (map-delete active-voting-delegations tx-sender))
)

;; Submits a new governance proposal targeting a named protocol parameter
(define-public (submit-governance-proposal
    (proposal-title (string-ascii 256))
    (proposal-description (string-utf8 1024))
    (target-parameter-name (string-ascii 64))
    (target-parameter-value (string-ascii 256))
)
    (let
        (
            (submitter-token-balance (get-participant-voting-power tx-sender))
            (next-proposal-id (+ (var-get total-proposals-submitted) u1))
            (configured-voting-window (var-get active-voting-window-in-blocks))
            (current-chain-height stacks-block-height)
        )
        (asserts! (is-valid-proposal-title proposal-title) ERR-MALFORMED-PROPOSAL-CONTENT)
        (asserts! (is-valid-proposal-description proposal-description) ERR-MALFORMED-PROPOSAL-CONTENT)
        (asserts! (is-valid-parameter-name target-parameter-name) ERR-MALFORMED-PARAMETER-INPUT)
        (asserts! (is-valid-parameter-value target-parameter-value) ERR-MALFORMED-PARAMETER-INPUT)
        (asserts! (>= submitter-token-balance (var-get minimum-proposal-token-requirement)) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (> configured-voting-window u0) ERR-INVALID-VOTING-WINDOW-DURATION)

        (map-set governance-proposals next-proposal-id {
            proposer-address: tx-sender,
            proposal-title: proposal-title,
            proposal-description: proposal-description,
            target-parameter-name: target-parameter-name,
            target-parameter-value: target-parameter-value,
            voting-start-block: current-chain-height,
            voting-end-block: (+ current-chain-height configured-voting-window),
            accumulated-votes-for: u0,
            accumulated-votes-against: u0,
            has-been-executed: false,
            did-proposal-pass: false
        })

        (var-set total-proposals-submitted next-proposal-id)
        (ok next-proposal-id)
    )
)

;; Casts a weighted ballot on an open governance proposal using the caller's net available power
(define-public (cast-weighted-ballot (proposal-id uint) (vote-in-favor bool))
    (let
        (
            (proposal-data (unwrap! (get-governance-proposal proposal-id) ERR-PROPOSAL-RECORD-NOT-FOUND))
            (net-available-power (get-net-available-voting-power tx-sender))
            (existing-ballot (get-voter-ballot proposal-id tx-sender))
        )
        (asserts! (is-none existing-ballot) ERR-DUPLICATE-BALLOT-DETECTED)
        (asserts! (> net-available-power u0) ERR-INSUFFICIENT-VOTER-POWER)
        (asserts! (is-voting-window-currently-open proposal-id) ERR-VOTING-WINDOW-ALREADY-CLOSED)

        (map-set voter-ballot-registry
            { proposal-id: proposal-id, voter-address: tx-sender }
            { voted-in-favor: vote-in-favor, voting-weight-applied: net-available-power }
        )

        (map-set governance-proposals proposal-id
            (merge proposal-data {
                accumulated-votes-for: (if vote-in-favor
                    (+ (get accumulated-votes-for proposal-data) net-available-power)
                    (get accumulated-votes-for proposal-data)
                ),
                accumulated-votes-against: (if vote-in-favor
                    (get accumulated-votes-against proposal-data)
                    (+ (get accumulated-votes-against proposal-data) net-available-power)
                )
            })
        )

        (ok true)
    )
)

;; Finalizes a concluded proposal, applies the parameter change if it passed quorum and majority
(define-public (finalize-and-execute-proposal (proposal-id uint))
    (let
        (
            (proposal-data (unwrap! (get-governance-proposal proposal-id) ERR-PROPOSAL-RECORD-NOT-FOUND))
            (combined-vote-total (+ (get accumulated-votes-for proposal-data) (get accumulated-votes-against proposal-data)))
            (required-quorum-pct (var-get minimum-quorum-percentage))
        )
        (asserts! (has-voting-window-concluded proposal-id) ERR-VOTING-WINDOW-STILL-OPEN)
        (asserts! (not (get has-been-executed proposal-data)) ERR-PROPOSAL-ALREADY-EXECUTED)
        (asserts! (>= (* combined-vote-total u100) required-quorum-pct) ERR-QUORUM-THRESHOLD-NOT-MET)

        (let
            (
                (proposal-achieved-majority (> (get accumulated-votes-for proposal-data) (get accumulated-votes-against proposal-data)))
            )
            (map-set governance-proposals proposal-id
                (merge proposal-data {
                    has-been-executed: true,
                    did-proposal-pass: proposal-achieved-majority
                })
            )

            (if proposal-achieved-majority
                (begin
                    (map-set protocol-parameter-registry
                        (get target-parameter-name proposal-data)
                        (get target-parameter-value proposal-data)
                    )
                    (ok { executed: true, passed: true })
                )
                (ok { executed: true, passed: false })
            )
        )
    )
)

;; Updates the number of blocks that define each proposal's open voting window
(define-public (update-voting-window-duration (new-window-in-blocks uint))
    (begin
        (asserts! (is-eq tx-sender governance-contract-owner) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (> new-window-in-blocks u0) ERR-INVALID-VOTING-WINDOW-DURATION)
        (asserts! (<= new-window-in-blocks u10000) ERR-INVALID-VOTING-WINDOW-DURATION)
        (ok (var-set active-voting-window-in-blocks new-window-in-blocks))
    )
)

;; Updates the minimum participation percentage required for a valid proposal outcome
(define-public (update-minimum-quorum-percentage (new-quorum-percentage uint))
    (begin
        (asserts! (is-eq tx-sender governance-contract-owner) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (> new-quorum-percentage u0) ERR-INVALID-QUORUM-PERCENTAGE)
        (asserts! (<= new-quorum-percentage u100) ERR-INVALID-QUORUM-PERCENTAGE)
        (ok (var-set minimum-quorum-percentage new-quorum-percentage))
    )
)

;; Updates the minimum token balance needed to submit a governance proposal
(define-public (update-proposal-token-requirement (new-token-requirement uint))
    (begin
        (asserts! (is-eq tx-sender governance-contract-owner) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (> new-token-requirement u0) ERR-INVALID-QUORUM-PERCENTAGE)
        (ok (var-set minimum-proposal-token-requirement new-token-requirement))
    )
)

;; Allows the governance owner to directly seed a named protocol parameter without a vote
(define-public (initialize-protocol-parameter (parameter-name (string-ascii 64)) (parameter-value (string-ascii 256)))
    (begin
        (asserts! (is-eq tx-sender governance-contract-owner) ERR-UNAUTHORIZED-ACCESS)
        (asserts! (is-valid-parameter-name parameter-name) ERR-MALFORMED-PARAMETER-INPUT)
        (asserts! (is-valid-parameter-value parameter-value) ERR-MALFORMED-PARAMETER-INPUT)
        (ok (map-set protocol-parameter-registry parameter-name parameter-value))
    )
)