# Ludic

Game mechanics IP protection on the Stacks blockchain. Ludic lets game developers register gameplay innovations and interaction patents on-chain before a competitor ships a clone. Immutable block-height timestamps combined with hashed innovation fingerprints serve as cryptographically verifiable prior-art proof.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Patent Lifecycle](#patent-lifecycle)
- [Fee Schedule](#fee-schedule)
- [Contract Functions](#contract-functions)
  - [Patent Registration](#patent-registration)
  - [Ownership Transfer](#ownership-transfer)
  - [Dispute System](#dispute-system)
  - [Licensing](#licensing)
  - [Admin](#admin)
  - [Read-Only](#read-only)
- [Error Reference](#error-reference)
- [Installation](#installation)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

Ludic is a Clarity smart contract deployed on the Stacks blockchain. It provides a permissionless, on-chain patent registry tailored to the game development industry. By submitting SHA-256 hashes of innovation specification documents and mechanic blueprints, developers establish timestamped prior art that cannot be retroactively altered. The contract enforces a review window before a patent becomes active, a fixed protection duration, a dispute resolution system backed by fee escrow, and a licensing mechanism so patent holders can monetize their registered innovations.

---

## Features

- **On-chain prior-art proof** — SHA-256 hashes of full specification documents and mechanic blueprints are stored immutably alongside the Stacks block height at the time of registration.
- **Duplicate prevention** — the `hash-to-patent` index ensures no two patents can share the same innovation hash.
- **Lifecycle enforcement** — patents move through well-defined states: PENDING, ACTIVE, DISPUTED, REVOKED, and EXPIRED, each governed by block-height conditions.
- **Dispute resolution** — any principal can challenge an active patent by submitting prior-art evidence and a fee held in escrow. A designated arbitrator resolves the dispute; the fee is returned to the challenger if the patent is revoked or kept as protocol revenue if upheld.
- **Licensing** — patent holders grant time-limited, optionally revocable licenses. Licensees pay fees directly to the licensor. License validity can be queried on-chain by any dApp or contract.
- **Ownership transfer** — transferable patents can be reassigned to a new owner while the patent is active and free of open disputes.
- **Fee treasury** — registration and upheld-dispute fees accumulate in the contract and can be withdrawn by the contract owner to any recipient.
- **Registrant index** — each principal maintains an on-chain list of up to 50 patent IDs for easy lookup.

---

## Patent Lifecycle

```
register-patent
      |
      v
  [PENDING]  <-- review window (~1 week / 1008 blocks)
      |
      | activate-patent (callable by anyone after review window)
      v
  [ACTIVE]   <-- protection window (~1 year / 52416 blocks)
      |                    |
      | file-dispute        | expire-patent (callable by anyone after expiry block)
      v                    v
  [DISPUTED]           [EXPIRED]
      |
      | resolve-dispute (arbitrator only)
      |
      +---> upheld  --> [ACTIVE]
      +---> revoked --> [REVOKED]
```

---

## Fee Schedule

| Action | Amount |
|---|---|
| Register patent | 5 STX (5,000,000 uSTX) |
| File dispute | 10 STX (10,000,000 uSTX) — held in escrow |
| Grant license (minimum) | 1 STX (1,000,000 uSTX) |

All registration fees and upheld-dispute fees flow to the contract treasury. Dispute fees are returned to the challenger if the patent is revoked.

---

## Contract Functions

### Patent Registration

---

#### `register-patent`

Registers a new gameplay innovation patent. Transfers the registration fee (5 STX) from the caller to the contract and records the patent in PENDING status.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `title` | `string-ascii 80` | Human-readable patent title |
| `description` | `string-ascii 256` | Short description of the innovation |
| `tags` | `string-ascii 128` | Comma-separated category tags |
| `innovation-hash` | `buff 32` | SHA-256 hash of the full innovation specification document |
| `mechanic-hash` | `buff 32` | SHA-256 hash of the specific interaction or mechanic blueprint |
| `transferable` | `bool` | Whether ownership of this patent can be transferred later |

**Returns** `(ok uint)` — the newly assigned patent ID.

**Errors** `ERR-ZERO-HASH` if `innovation-hash` is all zeroes. `ERR-ALREADY-REGISTERED` if the `innovation-hash` has been registered before.

---

#### `activate-patent`

Transitions a PENDING patent to ACTIVE once the review window (1008 blocks) has elapsed since registration. Any principal may call this function; no permission is required.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to activate |

**Returns** `(ok true)`

**Errors** `ERR-NOT-FOUND` if the patent does not exist. `ERR-INVALID-STATUS` if the patent is not PENDING or the review window has not yet passed.

---

#### `expire-patent`

Marks an ACTIVE patent as EXPIRED once its protection duration has elapsed. Any principal may call this function.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to expire |

**Returns** `(ok true)`

**Errors** `ERR-NOT-FOUND`, `ERR-INVALID-STATUS` if the patent is not ACTIVE, `ERR-EXPIRED` if the expiry block has not yet been reached.

---

### Ownership Transfer

---

#### `transfer-patent`

Transfers ownership of a transferable, ACTIVE patent to a new principal. The caller must be the current registrant. Transfer is blocked if the patent has an open dispute.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to transfer |
| `new-owner` | `principal` | Stacks address of the new owner |

**Returns** `(ok true)`

**Errors** `ERR-NOT-REGISTRANT`, `ERR-TRANSFER-BLOCKED` if `transferable` is false, `ERR-INVALID-STATUS` if not ACTIVE, `ERR-EXPIRED`, `ERR-DISPUTE-OPEN`.

---

### Dispute System

---

#### `file-dispute`

Challenges an ACTIVE patent by submitting a reason and a hash of prior-art evidence. The caller pays a 10 STX dispute fee held in escrow. Only one dispute may be open against a patent at a time.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent being challenged |
| `reason` | `string-ascii 256` | Human-readable explanation of the challenge |
| `evidence-hash` | `buff 32` | SHA-256 hash of the challenger's prior-art evidence document |

**Returns** `(ok uint)` — the dispute index for this patent.

**Errors** `ERR-NOT-FOUND`, `ERR-INVALID-STATUS` if not ACTIVE, `ERR-EXPIRED`, `ERR-ALREADY-DISPUTED` if a dispute is already open, `ERR-ZERO-HASH` if `evidence-hash` is all zeroes.

---

#### `resolve-dispute`

Called exclusively by the arbitrator to resolve an open dispute. Passing `upheld = true` restores the patent to ACTIVE and keeps the dispute fee as protocol revenue. Passing `upheld = false` revokes the patent and returns the dispute fee to the challenger.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the disputed patent |
| `upheld` | `bool` | `true` to uphold the patent; `false` to revoke it |

**Returns** `(ok bool)` — echoes the `upheld` value.

**Errors** `ERR-NOT-OWNER` if the caller is not the arbitrator, `ERR-NOT-FOUND`, `ERR-NO-DISPUTE` if no active dispute exists, `ERR-INVALID-STATUS` if the patent is not DISPUTED.

---

### Licensing

---

#### `grant-license`

The patent registrant grants a time-limited license to a licensee. The license fee is transferred directly from the licensee to the licensor at the time of granting. Only one active license per (patent, licensee) pair is allowed.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `patent-id` | `uint` | ID of the patent to license |
| `licensee` | `principal` | Address receiving the license |
| `duration` | `uint` | Length of the license in Stacks blocks |
| `fee-amount` | `uint` | Fee in uSTX the licensee pays (minimum 1,000,000) |
| `revocable` | `bool` | Whether the licensor may revoke the license before expiry |

**Returns** `(ok uint)` — the newly assigned license ID.

**Errors** `ERR-NOT-REGISTRANT`, `ERR-INVALID-STATUS` if not ACTIVE, `ERR-EXPIRED`, `ERR-LICENSE-EXISTS` if the licensee already holds a license, `ERR-FEE-TOO-LOW` if `fee-amount` is below the minimum.

---

#### `revoke-license`

The licensor revokes a revocable, active license before it expires. The revocable flag must have been set to `true` when the license was granted.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license to revoke |

**Returns** `(ok true)`

**Errors** `ERR-LICENSE-NOT-FOUND`, `ERR-NOT-REGISTRANT` if the caller is not the licensor, `ERR-TRANSFER-BLOCKED` if `revocable` is false, `ERR-INVALID-STATUS` if already inactive.

---

#### `relinquish-license`

The licensee voluntarily surrenders their active license. No fee is returned; this is a unilateral action by the licensee.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license to relinquish |

**Returns** `(ok true)`

**Errors** `ERR-LICENSE-NOT-FOUND`, `ERR-NOT-LICENSEE` if the caller is not the licensee, `ERR-INVALID-STATUS` if already inactive.

---

### Admin

---

#### `set-arbitrator`

Replaces the dispute arbitrator with a new principal. Only the contract owner may call this function.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `new-arbitrator` | `principal` | Address of the new arbitrator |

**Returns** `(ok true)`

**Errors** `ERR-NOT-OWNER`

---

#### `withdraw-fees`

Withdraws accumulated protocol fees from the contract treasury to a specified recipient. Only the contract owner may call this function.

**Parameters**

| Name | Type | Description |
|---|---|---|
| `recipient` | `principal` | Address to receive the withdrawn STX |
| `amount` | `uint` | Amount in uSTX to withdraw |

**Returns** `(ok true)`

**Errors** `ERR-NOT-OWNER`, `ERR-FEE-TOO-LOW` if `amount` exceeds the treasury balance.

---

### Read-Only

These functions do not modify state and can be called at no cost from any client.

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-patent` | `patent-id: uint` | `(optional patent)` | Full patent record by ID |
| `get-patent-by-hash` | `innovation-hash: (buff 32)` | `(optional patent)` | Patent record matching an innovation hash |
| `get-registrant-patents` | `registrant: principal` | `{ ids: (list 50 uint) }` | List of patent IDs registered by a principal |
| `get-dispute` | `patent-id: uint, dispute-index: uint` | `(optional dispute)` | Dispute record by patent ID and index |
| `get-active-dispute` | `patent-id: uint` | `(optional active-dispute)` | Currently open dispute for a patent, if any |
| `get-license` | `license-id: uint` | `(optional license)` | Full license record by ID |
| `get-license-for-patent-licensee` | `patent-id: uint, licensee: principal` | `(optional license)` | License record for a specific (patent, licensee) pair |
| `check-patent-active` | `patent-id: uint` | `bool` | Returns `true` if the patent is ACTIVE and not yet expired |
| `check-license-valid` | `patent-id: uint, licensee: principal` | `bool` | Returns `true` if the licensee holds a currently active, unexpired license |
| `get-next-patent-id` | — | `uint` | Next patent ID to be assigned |
| `get-next-license-id` | — | `uint` | Next license ID to be assigned |
| `get-total-fees-collected` | — | `uint` | Total uSTX accumulated in the treasury |
| `get-arbitrator` | — | `principal` | Current arbitrator address |
| `get-contract-info` | — | `{ ... }` | Aggregate view of contract configuration and counters |

---

## Error Reference

| Code | Constant | Meaning |
|---|---|---|
| u100 | `ERR-NOT-OWNER` | Caller is not the contract owner or arbitrator |
| u101 | `ERR-ALREADY-REGISTERED` | Innovation hash is already on-chain |
| u102 | `ERR-NOT-FOUND` | Patent or license record does not exist |
| u103 | `ERR-NOT-REGISTRANT` | Caller does not own the patent |
| u104 | `ERR-ALREADY-DISPUTED` | A dispute is already open for this patent |
| u105 | `ERR-NO-DISPUTE` | No active dispute found for this patent |
| u106 | `ERR-DISPUTE-OPEN` | Operation blocked because a dispute is in progress |
| u107 | `ERR-INVALID-STATUS` | Patent or license is in the wrong state for this operation |
| u108 | `ERR-ZERO-HASH` | Provided hash is all zeroes |
| u109 | `ERR-TITLE-TOO-LONG` | Title exceeds 80 characters |
| u110 | `ERR-DESC-TOO-LONG` | Description exceeds 256 characters |
| u111 | `ERR-TAGS-TOO-LONG` | Tags string exceeds 128 characters |
| u112 | `ERR-TRANSFER-BLOCKED` | Patent is marked non-transferable or license is non-revocable |
| u113 | `ERR-LICENSE-EXISTS` | Licensee already holds a license for this patent |
| u114 | `ERR-LICENSE-NOT-FOUND` | License record does not exist |
| u115 | `ERR-NOT-LICENSEE` | Caller is not the licensee |
| u116 | `ERR-EXPIRED` | Patent has passed its expiry block |
| u117 | `ERR-FEE-TOO-LOW` | Fee or withdrawal amount is below the minimum threshold |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- Node.js 18+ (optional, for front-end tooling)
- A Stacks wallet with STX for mainnet or testnet deployment

### Set up the project

```bash
# Install Clarinet via Homebrew (macOS / Linux)
brew install clarinet

# Or via cargo
cargo install clarinet

# Clone or create the project
clarinet new ludic
cd ludic

# Copy the contract into the contracts directory
cp ludic.clar contracts/ludic.clar
```

### Register the contract with Clarinet

Open `Clarinet.toml` and add the following entry under `[contracts]`:

```toml
[contracts.ludic]
path = "contracts/ludic.clar"
clarity_version = 2
epoch = "2.5"
```

### Run the test console

```bash
clarinet console
```

Inside the console you can interact with the contract immediately:

```clarity
(contract-call? .ludic get-contract-info)
```

### Run checks and tests

```bash
# Static analysis
clarinet check

# Run any unit tests in tests/
clarinet test
```

---

## Deployment

### Local devnet

```bash
clarinet devnet start
```

Clarinet will deploy all contracts listed in `Clarinet.toml` to a local Stacks node. The deploying address becomes `CONTRACT-OWNER` and the initial arbitrator.

### Testnet

1. Export your testnet private key or mnemonic into the Clarinet keychain configuration at `~/.clarinet/keychains/testnet.toml`.

2. Deploy the contract:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

3. Note the deployed contract principal printed to stdout, for example `ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM.ludic`.

4. Verify deployment using the Hiro Explorer:

```
https://explorer.hiro.so/txid/<deploy-tx-id>?chain=testnet
```

### Mainnet

> Before deploying to mainnet, have the contract audited by a qualified Clarity security researcher.

1. Ensure your mainnet wallet is funded with enough STX to cover deployment fees.

2. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. After deployment, confirm the contract is live:

```bash
stx call_read_only_contract_func \
  <your-address>.ludic \
  get-contract-info \
  --network mainnet
```

5. Optionally transfer the arbitrator role to a multisig or DAO-controlled address immediately after deployment:

```clarity
(contract-call? .ludic set-arbitrator '<multisig-address>)
```

---

## Security Considerations

- **Contract owner privileges** — the `CONTRACT-OWNER` constant is set to `tx-sender` at deploy time. This address can withdraw fees and reassign the arbitrator. Use a hardware wallet or multisig for production deployments.
- **Arbitrator trust** — the arbitrator can unilaterally revoke patents. A neutral third party, a multisig, or an on-chain governance contract should hold this role in production.
- **Hash pre-image secrecy** — the innovation hash and mechanic hash are stored on-chain. Do not submit hashes of documents you are not yet ready to disclose; the hash itself does not reveal content, but it does prove a document existed at registration time.
- **Registrant list cap** — each registrant can hold a maximum of 50 patent IDs. Applications relying on `get-registrant-patents` should account for this limit.
- **Block-time variability** — timing constants are expressed in Stacks blocks (~10 minutes each). Actual calendar durations may vary with network conditions.
- **No oracle dependency** — all state transitions are based solely on `stacks-block-height`, eliminating external oracle risk.