# Decentralized Protocol Governance Engine

A token-weighted on-chain governance system built in Clarity for the Stacks blockchain. This contract enables protocol participants to submit proposals, cast delegatable votes, enforce quorum thresholds, and automatically execute approved changes to named protocol parameters — all enforced entirely on-chain without relying on any off-chain coordination.

---

## Overview

The Decentralized Protocol Governance Engine gives token holders direct control over protocol-level parameters through a structured, transparent voting process. Participants register voting power, submit proposals targeting named parameters, cast weighted ballots, and finalize outcomes once a voting window concludes. If a proposal meets quorum and passes by simple majority, the targeted parameter is written on-chain automatically.

---

## Contract Details

- **Contract Name:** Decentralized Protocol Governance Engine
- **Language:** Clarity
- **Network:** Stacks Blockchain
- **Standard:** SIP-010 compatible voting power model

---

## Features

- Token-weighted voting with registered on-chain power
- Voting power delegation to other participants
- Proposal submission with title, description, and target parameter fields
- Configurable voting window duration (in blocks)
- Configurable quorum percentage threshold
- Configurable minimum token requirement to submit proposals
- Automatic on-chain parameter execution on passed proposals
- Immutable ballot registry preventing double voting
- Owner-controlled parameter seeding without a vote

---

## Data Structures

### governance-proposals
Stores all submitted proposals keyed by sequential proposal ID.

| Field | Type | Description |
|---|---|---|
| proposer-address | principal | Address of the participant who submitted the proposal |
| proposal-title | string-ascii 256 | Short title describing the proposal |
| proposal-description | string-utf8 1024 | Full description of the proposed change |
| target-parameter-name | string-ascii 64 | The name of the protocol parameter to be changed |
| target-parameter-value | string-ascii 256 | The new value to be applied to the target parameter |
| voting-start-block | uint | Block height at which voting opens |
| voting-end-block | uint | Block height at which voting closes |
| accumulated-votes-for | uint | Total weighted votes cast in favor |
| accumulated-votes-against | uint | Total weighted votes cast against |
| has-been-executed | bool | Whether the proposal has been finalized |
| did-proposal-pass | bool | Whether the proposal passed after execution |

### voter-ballot-registry
Tracks each participant's ballot per proposal to prevent duplicate voting.

| Field | Type | Description |
|---|---|---|
| voted-in-favor | bool | Whether the voter voted for or against |
| voting-weight-applied | uint | The net voting power applied to this ballot |

### participant-voting-power
Maps each participant's principal to their registered token balance.

### active-voting-delegations
Records active delegation relationships between delegators and delegates.

| Field | Type | Description |
|---|---|---|
| designated-delegate | principal | The participant receiving delegated power |
| delegated-token-amount | uint | The amount of power delegated |

### protocol-parameter-registry
Stores the current on-chain values of all protocol parameters updated through passed proposals.

---

## Public Functions

### register-participant-voting-power
Registers the caller's token amount as their voting power in the governance system.

```clarity
(register-participant-voting-power (token-amount uint))
```

- `token-amount` must be greater than zero
- Overwrites any previously registered value

---

### delegate-voting-power-to-participant
Delegates a portion of the caller's voting power to another participant.

```clarity
(delegate-voting-power-to-participant (delegate-address principal) (token-amount uint))
```

- Caller cannot delegate to themselves
- Delegated amount cannot exceed caller's registered power
- Only one active delegation per delegator is supported

---

### revoke-active-delegation
Removes any active delegation the caller has previously set.

```clarity
(revoke-active-delegation)
```

---

### submit-governance-proposal
Submits a new governance proposal targeting a named protocol parameter.

```clarity
(submit-governance-proposal
  (proposal-title (string-ascii 256))
  (proposal-description (string-utf8 1024))
  (target-parameter-name (string-ascii 64))
  (target-parameter-value (string-ascii 256))
)
```

- Caller must have registered voting power meeting or exceeding `minimum-proposal-token-requirement`
- All fields must be non-empty and within character limits
- Returns the new proposal ID on success

---

### cast-weighted-ballot
Casts a weighted ballot on an open governance proposal using the caller's net available power.

```clarity
(cast-weighted-ballot (proposal-id uint) (vote-in-favor bool))
```

- Each participant may only vote once per proposal
- Caller must have net available voting power greater than zero
- Voting window must still be open at the time of the call
- Net power is base power minus any delegated amounts

---

### finalize-and-execute-proposal
Finalizes a concluded proposal and applies the parameter change if it passed quorum and majority.

```clarity
(finalize-and-execute-proposal (proposal-id uint))
```

- Voting window must have fully concluded
- Proposal must not have already been executed
- Combined vote total must satisfy the quorum percentage threshold
- If passed, the target parameter is written to `protocol-parameter-registry`

---

### update-voting-window-duration
Updates the number of blocks that define each proposal's open voting window. Owner only.

```clarity
(update-voting-window-duration (new-window-in-blocks uint))
```

- Must be greater than zero and no greater than 10000 blocks

---

### update-minimum-quorum-percentage
Updates the minimum participation percentage required for a valid proposal outcome. Owner only.

```clarity
(update-minimum-quorum-percentage (new-quorum-percentage uint))
```

- Must be between 1 and 100 inclusive

---

### update-proposal-token-requirement
Updates the minimum token balance needed to submit a governance proposal. Owner only.

```clarity
(update-proposal-token-requirement (new-token-requirement uint))
```

---

### initialize-protocol-parameter
Allows the governance owner to directly seed a named protocol parameter without a vote.

```clarity
(initialize-protocol-parameter (parameter-name (string-ascii 64)) (parameter-value (string-ascii 256)))
```

- Intended for bootstrapping the protocol parameter registry before governance is active

---

## Read-Only Functions

| Function | Description |
|---|---|
| get-governance-proposal | Returns the full data record for a proposal by ID |
| get-voter-ballot | Returns a voter's recorded ballot for a specific proposal |
| get-participant-voting-power | Returns the raw registered power for a participant |
| get-active-delegation | Returns the active delegation record for a delegator |
| get-protocol-parameter | Returns the current value of a named protocol parameter |
| get-total-proposals-submitted | Returns the total number of proposals ever submitted |
| get-active-voting-window-duration | Returns the configured voting window in blocks |
| get-minimum-quorum-percentage | Returns the current quorum threshold percentage |
| get-minimum-proposal-token-requirement | Returns the minimum token balance to submit a proposal |
| get-proposal-voting-snapshot | Returns a full status snapshot of a proposal including vote totals, active state, quorum, and majority |
| get-net-available-voting-power | Returns a voter's power after subtracting any delegated amounts |

---

## Error Constants

| Constant | Code | Description |
|---|---|---|
| ERR-UNAUTHORIZED-ACCESS | u100 | Caller is not authorized to perform this action |
| ERR-PROPOSAL-RECORD-NOT-FOUND | u101 | No proposal exists for the given ID |
| ERR-VOTING-WINDOW-ALREADY-CLOSED | u102 | The proposal's voting window has ended |
| ERR-PROPOSAL-ALREADY-EXECUTED | u103 | The proposal has already been finalized |
| ERR-DUPLICATE-BALLOT-DETECTED | u104 | The caller has already voted on this proposal |
| ERR-QUORUM-THRESHOLD-NOT-MET | u105 | Participation did not meet the quorum requirement |
| ERR-MALFORMED-PROPOSAL-CONTENT | u106 | Proposal title or description failed validation |
| ERR-VOTING-WINDOW-STILL-OPEN | u107 | The proposal's voting window has not yet ended |
| ERR-MALFORMED-PARAMETER-INPUT | u108 | Parameter name or value failed validation |
| ERR-INSUFFICIENT-VOTER-POWER | u109 | Caller has zero or insufficient voting power |
| ERR-INVALID-VOTING-WINDOW-DURATION | u110 | Provided block duration is out of valid range |
| ERR-INVALID-QUORUM-PERCENTAGE | u111 | Provided quorum percentage is out of valid range |

---

## Governance Flow

```
1. Owner initializes protocol parameters via initialize-protocol-parameter
2. Participants register voting power via register-participant-voting-power
3. Participants optionally delegate power via delegate-voting-power-to-participant
4. Eligible participants submit proposals via submit-governance-proposal
5. Participants cast ballots via cast-weighted-ballot during the open voting window
6. After the window closes, anyone calls finalize-and-execute-proposal
7. If quorum and majority are met, the parameter change is written on-chain
```

---

## Configuration Defaults

| Parameter | Default Value | Description |
|---|---|---|
| active-voting-window-in-blocks | 1440 | Approximately 10 days on Stacks |
| minimum-quorum-percentage | 51 | 51% participation required |
| minimum-proposal-token-requirement | 100 | Minimum tokens to create a proposal |

---

## Delegation Rules

- A participant may delegate any portion of their power up to their full registered balance
- Delegated power is subtracted from the delegator's net available power at vote time
- Only one active delegation record is maintained per delegator
- Delegation does not automatically apply to the delegate; the delegate votes using their own registered power
- A delegator may revoke their delegation at any time before voting

---