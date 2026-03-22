;; Ludic - Game Mechanics IP Protection
;; Registers gameplay innovations and interaction patents on-chain
;; before a competitor ships a clone. Immutable timestamps + hashed
;; innovation fingerprints serve as prior-art proof.

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-ALREADY-REGISTERED   (err u101))
(define-constant ERR-NOT-FOUND            (err u102))
(define-constant ERR-NOT-REGISTRANT       (err u103))
(define-constant ERR-ALREADY-DISPUTED     (err u104))
(define-constant ERR-NO-DISPUTE           (err u105))
(define-constant ERR-DISPUTE-OPEN         (err u106))
(define-constant ERR-INVALID-STATUS       (err u107))
(define-constant ERR-ZERO-HASH            (err u108))
(define-constant ERR-TITLE-TOO-LONG       (err u109))
(define-constant ERR-DESC-TOO-LONG        (err u110))
(define-constant ERR-TAGS-TOO-LONG        (err u111))
(define-constant ERR-TRANSFER-BLOCKED     (err u112))
(define-constant ERR-LICENSE-EXISTS       (err u113))
(define-constant ERR-LICENSE-NOT-FOUND    (err u114))
(define-constant ERR-NOT-LICENSEE         (err u115))
(define-constant ERR-EXPIRED              (err u116))
(define-constant ERR-FEE-TOO-LOW          (err u117))

;; Patent status codes
(define-constant STATUS-PENDING   u0)   ;; registered, under review window
(define-constant STATUS-ACTIVE    u1)   ;; confirmed, prior-art established
(define-constant STATUS-DISPUTED  u2)   ;; under dispute resolution
(define-constant STATUS-REVOKED   u3)   ;; revoked after dispute
(define-constant STATUS-EXPIRED   u4)   ;; past expiry block

;; Timing constants (in Stacks blocks, ~10 min/block)
;; 144 blocks ~ 1 day, 1008 ~ 1 week, 52416 ~ 1 year
(define-constant REVIEW-WINDOW       u1008)   ;; 1 week before ACTIVE
(define-constant PATENT-DURATION     u52416)  ;; ~1 year of protection
(define-constant DISPUTE-WINDOW      u2016)   ;; 2 weeks to file dispute
(define-constant DISPUTE-RESOLUTION  u4032)   ;; 4 weeks to resolve

;; Fee in micro-STX
(define-constant REGISTRATION-FEE    u5000000)   ;; 5 STX
(define-constant DISPUTE-FEE         u10000000)  ;; 10 STX
(define-constant LICENSE-BASE-FEE    u1000000)   ;; 1 STX minimum

;; String limits
(define-constant MAX-TITLE-LEN  u80)
(define-constant MAX-DESC-LEN   u256)
(define-constant MAX-TAGS-LEN   u128)

;; ============================================================
;; Data Variables
;; ============================================================

(define-data-var next-patent-id        uint u1)
(define-data-var next-license-id       uint u1)
(define-data-var total-fees-collected  uint u0)
(define-data-var dispute-arbitrator    principal CONTRACT-OWNER)

;; ============================================================
;; Data Maps
;; ============================================================

;; Core patent registry
(define-map patents
  { patent-id: uint }
  {
    registrant:      principal,
    title:           (string-ascii 80),
    description:     (string-ascii 256),
    tags:            (string-ascii 128),
    ;; SHA-256 hash of the full innovation specification document
    innovation-hash: (buff 32),
    ;; Secondary hash for the interaction/mechanic blueprint
    mechanic-hash:   (buff 32),
    status:          uint,
    registered-at:   uint,   ;; stacks-block-height at registration
    active-at:       uint,   ;; block when ACTIVE status begins
    expires-at:      uint,   ;; block when patent expires
    dispute-count:   uint,
    transferable:    bool
  }
)

;; Lookup: hash -> patent-id (prevent duplicate innovation hashes)
(define-map hash-to-patent
  { innovation-hash: (buff 32) }
  { patent-id: uint }
)

;; Registrant index: principal -> list of patent IDs (up to 50)
(define-map registrant-patents
  { registrant: principal }
  { ids: (list 50 uint) }
)

;; Dispute records
(define-map disputes
  { patent-id: uint, dispute-index: uint }
  {
    challenger:    principal,
    reason:        (string-ascii 256),
    ;; Hash of challenger's prior-art evidence document
    evidence-hash: (buff 32),
    filed-at:      uint,
    resolved-at:   uint,
    outcome:       (optional bool)   ;; true = patent upheld, false = revoked
  }
)

;; Active dispute tracker
(define-map active-dispute
  { patent-id: uint }
  { dispute-index: uint, filed-at: uint }
)

;; License grants
(define-map licenses
  { license-id: uint }
  {
    patent-id:   uint,
    licensor:    principal,
    licensee:    principal,
    fee-paid:    uint,
    granted-at:  uint,
    expires-at:  uint,
    revocable:   bool,
    active:      bool
  }
)

;; Lookup: (patent-id, licensee) -> license-id
(define-map patent-licensee
  { patent-id: uint, licensee: principal }
  { license-id: uint }
)

;; Fee escrow for disputes (returned if patent upheld, kept if revoked)
(define-map dispute-escrow
  { patent-id: uint, dispute-index: uint }
  { amount: uint }
)

;; ============================================================
;; Private Helpers
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-arbitrator)
  (is-eq tx-sender (var-get dispute-arbitrator))
)

(define-private (get-patent-or-err (patent-id uint))
  (ok (unwrap! (map-get? patents { patent-id: patent-id }) ERR-NOT-FOUND))
)

(define-private (current-block)
  stacks-block-height
)

(define-private (patent-is-active (patent-id uint))
  (match (map-get? patents { patent-id: patent-id })
    entry (and
             (is-eq (get status entry) STATUS-ACTIVE)
             (< stacks-block-height (get expires-at entry)))
    false
  )
)

;; Append patent-id to registrant's list (no-op if list is full)
(define-private (record-registrant-patent (registrant principal) (patent-id uint))
  (let (
    (current (default-to { ids: (list) }
                (map-get? registrant-patents { registrant: registrant })))
    (updated (unwrap-panic (as-max-len? (append (get ids current) patent-id) u50)))
  )
    (map-set registrant-patents { registrant: registrant } { ids: updated })
  )
)

(define-private (collect-fee (amount uint))
  (var-set total-fees-collected (+ (var-get total-fees-collected) amount))
)

;; ============================================================
;; Public: Patent Registration
;; ============================================================

;; Register a new gameplay innovation patent.
;; innovation-hash  - SHA-256 of the full spec/design doc
;; mechanic-hash    - SHA-256 of the specific interaction/mechanic blueprint
;; transferable     - whether ownership can be transferred later
(define-public (register-patent
    (title           (string-ascii 80))
    (description     (string-ascii 256))
    (tags            (string-ascii 128))
    (innovation-hash (buff 32))
    (mechanic-hash   (buff 32))
    (transferable    bool))
  (let (
    (patent-id (var-get next-patent-id))
    (now       stacks-block-height)
  )
    ;; Validations
    (asserts! (not (is-eq innovation-hash 0x0000000000000000000000000000000000000000000000000000000000000000))
              ERR-ZERO-HASH)
    (asserts! (is-none (map-get? hash-to-patent { innovation-hash: innovation-hash }))
              ERR-ALREADY-REGISTERED)

    ;; Collect registration fee
    (try! (stx-transfer? REGISTRATION-FEE tx-sender (as-contract tx-sender)))
    (collect-fee REGISTRATION-FEE)

    ;; Write patent record
    (map-set patents { patent-id: patent-id }
      {
        registrant:      tx-sender,
        title:           title,
        description:     description,
        tags:            tags,
        innovation-hash: innovation-hash,
        mechanic-hash:   mechanic-hash,
        status:          STATUS-PENDING,
        registered-at:   now,
        active-at:       (+ now REVIEW-WINDOW),
        expires-at:      (+ now REVIEW-WINDOW PATENT-DURATION),
        dispute-count:   u0,
        transferable:    transferable
      }
    )
    (map-set hash-to-patent { innovation-hash: innovation-hash } { patent-id: patent-id })
    (record-registrant-patent tx-sender patent-id)

    (var-set next-patent-id (+ patent-id u1))
    (print {
      event:         "patent-registered",
      patent-id:     patent-id,
      registrant:    tx-sender,
      title:         title,
      registered-at: now,
      active-at:     (+ now REVIEW-WINDOW)
    })
    (ok patent-id)
  )
)

;; Transition a PENDING patent to ACTIVE once the review window has passed.
;; Anyone may call this - it simply checks the block height condition.
(define-public (activate-patent (patent-id uint))
  (let (
    (entry (try! (get-patent-or-err patent-id)))
    (now   stacks-block-height)
  )
    (asserts! (is-eq (get status entry) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (>= now (get active-at entry))             ERR-INVALID-STATUS)

    (map-set patents { patent-id: patent-id }
      (merge entry { status: STATUS-ACTIVE })
    )
    (print { event: "patent-activated", patent-id: patent-id, block: now })
    (ok true)
  )
)

;; Mark a patent as expired when its duration has elapsed.
(define-public (expire-patent (patent-id uint))
  (let (
    (entry (try! (get-patent-or-err patent-id)))
    (now   stacks-block-height)
  )
    (asserts! (is-eq (get status entry) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (>= now (get expires-at entry))           ERR-EXPIRED)

    (map-set patents { patent-id: patent-id }
      (merge entry { status: STATUS-EXPIRED })
    )
    (print { event: "patent-expired", patent-id: patent-id, block: now })
    (ok true)
  )
)

;; ============================================================
;; Public: Patent Ownership Transfer
;; ============================================================

(define-public (transfer-patent (patent-id uint) (new-owner principal))
  (let (
    (entry (try! (get-patent-or-err patent-id)))
    (now   stacks-block-height)
  )
    (asserts! (is-eq tx-sender (get registrant entry))  ERR-NOT-REGISTRANT)
    (asserts! (get transferable entry)                   ERR-TRANSFER-BLOCKED)
    (asserts! (is-eq (get status entry) STATUS-ACTIVE)   ERR-INVALID-STATUS)
    (asserts! (< now (get expires-at entry))              ERR-EXPIRED)
    (asserts! (is-none (map-get? active-dispute { patent-id: patent-id }))
              ERR-DISPUTE-OPEN)

    (map-set patents { patent-id: patent-id }
      (merge entry { registrant: new-owner })
    )
    (record-registrant-patent new-owner patent-id)
    (print {
      event:     "patent-transferred",
      patent-id: patent-id,
      from:      tx-sender,
      to:        new-owner
    })
    (ok true)
  )
)

;; ============================================================
;; Public: Dispute System
;; ============================================================

;; File a dispute against an active patent, providing prior-art evidence.
(define-public (file-dispute
    (patent-id     uint)
    (reason        (string-ascii 256))
    (evidence-hash (buff 32)))
  (let (
    (entry         (try! (get-patent-or-err patent-id)))
    (now           stacks-block-height)
    (dispute-index (get dispute-count entry))
  )
    (asserts! (is-eq (get status entry) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (< now (get expires-at entry))            ERR-EXPIRED)
    (asserts! (is-none (map-get? active-dispute { patent-id: patent-id }))
              ERR-ALREADY-DISPUTED)
    (asserts! (not (is-eq evidence-hash 0x0000000000000000000000000000000000000000000000000000000000000000))
              ERR-ZERO-HASH)

    ;; Collect dispute fee into escrow
    (try! (stx-transfer? DISPUTE-FEE tx-sender (as-contract tx-sender)))

    ;; Write dispute record
    (map-set disputes { patent-id: patent-id, dispute-index: dispute-index }
      {
        challenger:    tx-sender,
        reason:        reason,
        evidence-hash: evidence-hash,
        filed-at:      now,
        resolved-at:   u0,
        outcome:       none
      }
    )
    (map-set active-dispute { patent-id: patent-id }
      { dispute-index: dispute-index, filed-at: now }
    )
    (map-set dispute-escrow { patent-id: patent-id, dispute-index: dispute-index }
      { amount: DISPUTE-FEE }
    )
    ;; Update patent status and dispute count
    (map-set patents { patent-id: patent-id }
      (merge entry {
        status:        STATUS-DISPUTED,
        dispute-count: (+ dispute-index u1)
      })
    )
    (print {
      event:         "dispute-filed",
      patent-id:     patent-id,
      dispute-index: dispute-index,
      challenger:    tx-sender,
      evidence-hash: evidence-hash,
      filed-at:      now
    })
    (ok dispute-index)
  )
)

;; Arbitrator resolves a dispute.
;; upheld = true  -> patent stays ACTIVE, challenger loses fee
;; upheld = false -> patent is REVOKED, challenger gets fee back
(define-public (resolve-dispute (patent-id uint) (upheld bool))
  (let (
    (entry         (try! (get-patent-or-err patent-id)))
    (now           stacks-block-height)
    (active-d      (unwrap! (map-get? active-dispute { patent-id: patent-id }) ERR-NO-DISPUTE))
    (dispute-index (get dispute-index active-d))
    (dispute-rec   (unwrap! (map-get? disputes { patent-id: patent-id, dispute-index: dispute-index }) ERR-NO-DISPUTE))
    (escrow-rec    (unwrap! (map-get? dispute-escrow { patent-id: patent-id, dispute-index: dispute-index }) ERR-NO-DISPUTE))
  )
    (asserts! (is-arbitrator)                             ERR-NOT-OWNER)
    (asserts! (is-eq (get status entry) STATUS-DISPUTED)  ERR-INVALID-STATUS)

    ;; Update dispute record with outcome
    (map-set disputes { patent-id: patent-id, dispute-index: dispute-index }
      (merge dispute-rec { resolved-at: now, outcome: (some upheld) })
    )
    ;; Clear active dispute and escrow
    (map-delete active-dispute { patent-id: patent-id })
    (map-delete dispute-escrow { patent-id: patent-id, dispute-index: dispute-index })

    (if upheld
      ;; Patent upheld: restore ACTIVE, keep dispute fee as protocol revenue
      (begin
        (map-set patents { patent-id: patent-id }
          (merge entry { status: STATUS-ACTIVE })
        )
        (collect-fee DISPUTE-FEE)
        (print { event: "dispute-resolved-upheld", patent-id: patent-id, block: now })
      )
      ;; Patent revoked: return dispute fee to challenger
      (begin
        (map-set patents { patent-id: patent-id }
          (merge entry { status: STATUS-REVOKED })
        )
        (try! (as-contract (stx-transfer? DISPUTE-FEE tx-sender (get challenger dispute-rec))))
        (print { event: "dispute-resolved-revoked", patent-id: patent-id, block: now })
      )
    )
    (ok upheld)
  )
)

;; ============================================================
;; Public: Licensing
;; ============================================================

;; Patent owner grants a time-limited license to a licensee.
;; The licensee must have pre-approved the STX transfer (fee-amount to licensor).
(define-public (grant-license
    (patent-id   uint)
    (licensee    principal)
    (duration    uint)
    (fee-amount  uint)
    (revocable   bool))
  (let (
    (entry      (try! (get-patent-or-err patent-id)))
    (now        stacks-block-height)
    (license-id (var-get next-license-id))
    (expiry     (+ now duration))
  )
    (asserts! (is-eq tx-sender (get registrant entry)) ERR-NOT-REGISTRANT)
    (asserts! (is-eq (get status entry) STATUS-ACTIVE)  ERR-INVALID-STATUS)
    (asserts! (< now (get expires-at entry))             ERR-EXPIRED)
    (asserts! (is-none (map-get? patent-licensee { patent-id: patent-id, licensee: licensee }))
              ERR-LICENSE-EXISTS)
    (asserts! (>= fee-amount LICENSE-BASE-FEE)           ERR-FEE-TOO-LOW)

    ;; Licensee pays fee directly to licensor
    (try! (stx-transfer? fee-amount licensee tx-sender))

    (map-set licenses { license-id: license-id }
      {
        patent-id:  patent-id,
        licensor:   tx-sender,
        licensee:   licensee,
        fee-paid:   fee-amount,
        granted-at: now,
        expires-at: expiry,
        revocable:  revocable,
        active:     true
      }
    )
    (map-set patent-licensee { patent-id: patent-id, licensee: licensee }
      { license-id: license-id }
    )

    (var-set next-license-id (+ license-id u1))
    (print {
      event:      "license-granted",
      license-id: license-id,
      patent-id:  patent-id,
      licensor:   tx-sender,
      licensee:   licensee,
      expires-at: expiry
    })
    (ok license-id)
  )
)

;; Licensor revokes a revocable license before it expires.
(define-public (revoke-license (license-id uint))
  (let (
    (lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-LICENSE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get licensor lic)) ERR-NOT-REGISTRANT)
    (asserts! (get revocable lic)                   ERR-TRANSFER-BLOCKED)
    (asserts! (get active lic)                      ERR-INVALID-STATUS)

    (map-set licenses { license-id: license-id }
      (merge lic { active: false })
    )
    (map-delete patent-licensee { patent-id: (get patent-id lic), licensee: (get licensee lic) })
    (print { event: "license-revoked", license-id: license-id, licensor: tx-sender })
    (ok true)
  )
)

;; Licensee voluntarily relinquishes their license.
(define-public (relinquish-license (license-id uint))
  (let (
    (lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-LICENSE-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get licensee lic)) ERR-NOT-LICENSEE)
    (asserts! (get active lic)                      ERR-INVALID-STATUS)

    (map-set licenses { license-id: license-id }
      (merge lic { active: false })
    )
    (map-delete patent-licensee { patent-id: (get patent-id lic), licensee: (get licensee lic) })
    (print { event: "license-relinquished", license-id: license-id, licensee: tx-sender })
    (ok true)
  )
)

;; ============================================================
;; Admin
;; ============================================================

;; Transfer arbitrator role to a new principal (contract owner only).
(define-public (set-arbitrator (new-arbitrator principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (var-set dispute-arbitrator new-arbitrator)
    (print { event: "arbitrator-updated", new-arbitrator: new-arbitrator })
    (ok true)
  )
)

;; Withdraw accumulated contract fees to a recipient (contract owner only).
(define-public (withdraw-fees (recipient principal) (amount uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-OWNER)
    (asserts! (<= amount (var-get total-fees-collected)) ERR-FEE-TOO-LOW)
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set total-fees-collected (- (var-get total-fees-collected) amount))
    (print { event: "fees-withdrawn", recipient: recipient, amount: amount })
    (ok true)
  )
)

;; ============================================================
;; Read-Only Functions
;; ============================================================

(define-read-only (get-patent (patent-id uint))
  (map-get? patents { patent-id: patent-id })
)

(define-read-only (get-patent-by-hash (innovation-hash (buff 32)))
  (match (map-get? hash-to-patent { innovation-hash: innovation-hash })
    ref (map-get? patents { patent-id: (get patent-id ref) })
    none
  )
)

(define-read-only (get-registrant-patents (registrant principal))
  (default-to { ids: (list) }
    (map-get? registrant-patents { registrant: registrant }))
)

(define-read-only (get-dispute (patent-id uint) (dispute-index uint))
  (map-get? disputes { patent-id: patent-id, dispute-index: dispute-index })
)

(define-read-only (get-active-dispute (patent-id uint))
  (map-get? active-dispute { patent-id: patent-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-license-for-patent-licensee (patent-id uint) (licensee principal))
  (match (map-get? patent-licensee { patent-id: patent-id, licensee: licensee })
    ref (map-get? licenses { license-id: (get license-id ref) })
    none
  )
)

(define-read-only (check-patent-active (patent-id uint))
  (patent-is-active patent-id)
)

;; Check if a principal holds a currently valid license for a patent.
(define-read-only (check-license-valid (patent-id uint) (licensee principal))
  (match (map-get? patent-licensee { patent-id: patent-id, licensee: licensee })
    ref (match (map-get? licenses { license-id: (get license-id ref) })
           lic (and
                  (get active lic)
                  (< stacks-block-height (get expires-at lic)))
           false)
    false
  )
)

(define-read-only (get-next-patent-id)
  (var-get next-patent-id)
)

(define-read-only (get-next-license-id)
  (var-get next-license-id)
)

(define-read-only (get-total-fees-collected)
  (var-get total-fees-collected)
)

(define-read-only (get-arbitrator)
  (var-get dispute-arbitrator)
)

(define-read-only (get-contract-info)
  {
    owner:                  CONTRACT-OWNER,
    arbitrator:             (var-get dispute-arbitrator),
    next-patent-id:         (var-get next-patent-id),
    next-license-id:        (var-get next-license-id),
    total-fees-collected:   (var-get total-fees-collected),
    registration-fee:       REGISTRATION-FEE,
    dispute-fee:            DISPUTE-FEE,
    license-base-fee:       LICENSE-BASE-FEE,
    review-window-blocks:   REVIEW-WINDOW,
    patent-duration-blocks: PATENT-DURATION,
    dispute-window-blocks:  DISPUTE-WINDOW
  }
)
