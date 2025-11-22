;; Split Payment Protocol Smart Contract
;; Enables automatic payment splitting among multiple recipients with configurable shares

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-already-exists (err u204))
(define-constant err-insufficient-balance (err u205))
(define-constant err-invalid-percentage (err u206))
(define-constant err-recipient-limit (err u207))
(define-constant err-already-claimed (err u208))
(define-constant err-nothing-to-claim (err u209))
(define-constant err-split-inactive (err u210))
(define-constant err-payment-failed (err u211))

;; Data Variables
(define-data-var split-id-nonce uint u0)
(define-data-var payment-id-nonce uint u0)
(define-data-var max-recipients uint u20)

;; Split Status
(define-constant status-active u1)
(define-constant status-paused u2)
(define-constant status-closed u3)

;; Data Maps

;; Store split configurations
(define-map splits
  { split-id: uint }
  {
    creator: principal,
    name: (string-ascii 100),
    description: (string-ascii 300),
    total-recipients: uint,
    status: uint,
    total-received: uint,
    total-distributed: uint,
    is-immutable: bool,
    created-at: uint
  }
)

;; Store recipient shares in a split
(define-map split-recipients
  { split-id: uint, recipient: principal }
  {
    percentage: uint,
    total-received: uint,
    total-claimed: uint,
    claimable-balance: uint,
    is-active: bool
  }
)

;; Store payment records
(define-map payments
  { payment-id: uint }
  {
    split-id: uint,
    payer: principal,
    amount: uint,
    payment-time: uint,
    is-distributed: bool
  }
)

;; Track all recipients for a split
(define-map split-recipient-list
  { split-id: uint, index: uint }
  { recipient: principal }
)

;; Track user's splits
(define-map user-splits
  { user: principal, split-id: uint }
  { is-member: bool }
)

;; Emergency withdrawal tracking
(define-map emergency-withdrawals
  { split-id: uint, recipient: principal }
  { amount: uint, withdrawn-at: uint }
)

;; Read-only functions

;; Get split details
(define-read-only (get-split-details (split-id uint))
  (map-get? splits { split-id: split-id })
)

;; Get recipient details in a split
(define-read-only (get-recipient-details (split-id uint) (recipient principal))
  (map-get? split-recipients { split-id: split-id, recipient: recipient })
)

;; Get payment details
(define-read-only (get-payment-details (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get recipient from list
(define-read-only (get-recipient-at-index (split-id uint) (index uint))
  (map-get? split-recipient-list { split-id: split-id, index: index })
)

;; Check if user is member of split
(define-read-only (is-split-member (user principal) (split-id uint))
  (default-to false (get is-member (map-get? user-splits { user: user, split-id: split-id })))
)

;; Get split nonce
(define-read-only (get-split-nonce)
  (var-get split-id-nonce)
)

;; Get payment nonce
(define-read-only (get-payment-nonce)
  (var-get payment-id-nonce)
)

;; Calculate claimable amount for recipient
(define-read-only (calculate-claimable (split-id uint) (recipient principal))
  (match (map-get? split-recipients { split-id: split-id, recipient: recipient })
    recipient-data (ok (get claimable-balance recipient-data))
    (err err-not-found)
  )
)

;; Helper function to process single recipient addition
(define-private (process-recipient-addition
  (recipient-info { recipient: principal, percentage: uint })
  (context { split-id: uint, index: uint }))
  (let
    (
      (split-id (get split-id context))
      (index (get index context))
      (recipient (get recipient recipient-info))
      (percentage (get percentage recipient-info))
    )
    ;; Add recipient to split
    (map-set split-recipients
      { split-id: split-id, recipient: recipient }
      {
        percentage: percentage,
        total-received: u0,
        total-claimed: u0,
        claimable-balance: u0,
        is-active: true
      }
    )
    
    ;; Add to recipient list
    (map-set split-recipient-list
      { split-id: split-id, index: index }
      { recipient: recipient }
    )
    
    ;; Track user membership
    (map-set user-splits
      { user: recipient, split-id: split-id }
      { is-member: true }
    )
    
    ;; Return updated context
    { split-id: split-id, index: (+ index u1) }
  )
)

;; Helper function to distribute to single recipient
(define-private (distribute-to-recipient
  (recipient-index uint)
  (context { split-id: uint, amount: uint, success: bool }))
  (let
    (
      (split-id (get split-id context))
      (total-amount (get amount context))
    )
    (match (map-get? split-recipient-list { split-id: split-id, index: recipient-index })
      recipient-entry
        (let
          (
            (recipient (get recipient recipient-entry))
          )
          (match (map-get? split-recipients { split-id: split-id, recipient: recipient })
            recipient-data
              (let
                (
                  (recipient-share (/ (* total-amount (get percentage recipient-data)) u100))
                )
                ;; Update recipient balance
                (map-set split-recipients
                  { split-id: split-id, recipient: recipient }
                  (merge recipient-data {
                    total-received: (+ (get total-received recipient-data) recipient-share),
                    claimable-balance: (+ (get claimable-balance recipient-data) recipient-share)
                  })
                )
                
                { split-id: split-id, amount: total-amount, success: true }
              )
            context
          )
        )
      context
    )
  )
)

;; Public functions

;; Create a new split payment configuration
(define-public (create-split
  (name (string-ascii 100))
  (description (string-ascii 300))
  (recipients (list 20 principal))
  (percentages (list 20 uint))
  (is-immutable bool))
  (let
    (
      (new-split-id (+ (var-get split-id-nonce) u1))
      (recipient-count (len recipients))
      (total-percentage (fold + percentages u0))
      (recipient-data (map create-recipient-tuple recipients percentages))
    )
    ;; Validate inputs
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> recipient-count u0) err-invalid-input)
    (asserts! (<= recipient-count (var-get max-recipients)) err-recipient-limit)
    (asserts! (is-eq (len recipients) (len percentages)) err-invalid-input)
    (asserts! (is-eq total-percentage u100) err-invalid-percentage)
    
    ;; Create split
    (map-set splits
      { split-id: new-split-id }
      {
        creator: tx-sender,
        name: name,
        description: description,
        total-recipients: recipient-count,
        status: status-active,
        total-received: u0,
        total-distributed: u0,
        is-immutable: is-immutable,
        created-at: burn-block-height
      }
    )
    
    ;; Add all recipients using fold
    (fold process-recipient-addition 
      recipient-data 
      { split-id: new-split-id, index: u0 })
    
    ;; Increment nonce
    (var-set split-id-nonce new-split-id)
    
    (ok new-split-id)
  )
)

;; Helper to create recipient tuple
(define-private (create-recipient-tuple (recipient principal) (percentage uint))
  { recipient: recipient, percentage: percentage }
)

;; Send payment to split
(define-public (send-payment (split-id uint) (amount uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
      (new-payment-id (+ (var-get payment-id-nonce) u1))
      (recipient-count (get total-recipients split-data))
      (indices (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19))
      (relevant-indices (unwrap! (slice? indices u0 recipient-count) err-invalid-input))
    )
    ;; Validate split is active
    (asserts! (is-eq (get status split-data) status-active) err-split-inactive)
    
    ;; Validate amount
    (asserts! (> amount u0) err-invalid-input)
    
    ;; Transfer payment to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Record payment
    (map-set payments
      { payment-id: new-payment-id }
      {
        split-id: split-id,
        payer: tx-sender,
        amount: amount,
        payment-time: burn-block-height,
        is-distributed: false
      }
    )
    
    ;; Update split totals
    (map-set splits
      { split-id: split-id }
      (merge split-data {
        total-received: (+ (get total-received split-data) amount)
      })
    )
    
    ;; Distribute to all recipients using fold
    (fold distribute-to-recipient
      relevant-indices
      { split-id: split-id, amount: amount, success: true })
    
    ;; Mark payment as distributed
    (map-set payments
      { payment-id: new-payment-id }
      {
        split-id: split-id,
        payer: tx-sender,
        amount: amount,
        payment-time: burn-block-height,
        is-distributed: true
      }
    )
    
    ;; Increment payment nonce
    (var-set payment-id-nonce new-payment-id)
    
    (ok new-payment-id)
  )
)

;; Claim available balance
(define-public (claim-balance (split-id uint))
  (let
    (
      (recipient-data (unwrap! (map-get? split-recipients { split-id: split-id, recipient: tx-sender }) err-not-found))
      (claimable (get claimable-balance recipient-data))
    )
    ;; Validate claimable amount
    (asserts! (> claimable u0) err-nothing-to-claim)
    
    ;; Validate recipient is active
    (asserts! (get is-active recipient-data) err-unauthorized)
    
    ;; Transfer claimable amount
    (try! (as-contract (stx-transfer? claimable tx-sender (unwrap-panic (some tx-sender)))))
    
    ;; Update recipient data
    (map-set split-recipients
      { split-id: split-id, recipient: tx-sender }
      (merge recipient-data {
        total-claimed: (+ (get total-claimed recipient-data) claimable),
        claimable-balance: u0
      })
    )
    
    ;; Update split totals
    (match (map-get? splits { split-id: split-id })
      split-data
        (map-set splits
          { split-id: split-id }
          (merge split-data {
            total-distributed: (+ (get total-distributed split-data) claimable)
          })
        )
      false
    )
    
    (ok claimable)
  )
)

;; Update recipient percentage (only if split is mutable)
(define-public (update-recipient-percentage
  (split-id uint)
  (recipient principal)
  (new-percentage uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
      (recipient-data (unwrap! (map-get? split-recipients { split-id: split-id, recipient: recipient }) err-not-found))
    )
    ;; Only creator can update
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Must not be immutable
    (asserts! (not (get is-immutable split-data)) err-unauthorized)
    
    ;; Validate percentage
    (asserts! (<= new-percentage u100) err-invalid-percentage)
    
    ;; Update recipient
    (map-set split-recipients
      { split-id: split-id, recipient: recipient }
      (merge recipient-data { percentage: new-percentage })
    )
    
    (ok true)
  )
)

;; Add new recipient (only if split is mutable)
(define-public (add-recipient
  (split-id uint)
  (recipient principal)
  (percentage uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
      (current-count (get total-recipients split-data))
    )
    ;; Only creator can add
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Must not be immutable
    (asserts! (not (get is-immutable split-data)) err-unauthorized)
    
    ;; Check recipient limit
    (asserts! (< current-count (var-get max-recipients)) err-recipient-limit)
    
    ;; Check recipient doesn't already exist
    (asserts! (is-none (map-get? split-recipients { split-id: split-id, recipient: recipient })) err-already-exists)
    
    ;; Validate percentage
    (asserts! (<= percentage u100) err-invalid-percentage)
    
    ;; Add recipient
    (map-set split-recipients
      { split-id: split-id, recipient: recipient }
      {
        percentage: percentage,
        total-received: u0,
        total-claimed: u0,
        claimable-balance: u0,
        is-active: true
      }
    )
    
    ;; Add to recipient list
    (map-set split-recipient-list
      { split-id: split-id, index: current-count }
      { recipient: recipient }
    )
    
    ;; Track user membership
    (map-set user-splits
      { user: recipient, split-id: split-id }
      { is-member: true }
    )
    
    ;; Update split
    (map-set splits
      { split-id: split-id }
      (merge split-data { total-recipients: (+ current-count u1) })
    )
    
    (ok true)
  )
)

;; Remove recipient (only if split is mutable)
(define-public (remove-recipient (split-id uint) (recipient principal))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
      (recipient-data (unwrap! (map-get? split-recipients { split-id: split-id, recipient: recipient }) err-not-found))
      (claimable (get claimable-balance recipient-data))
    )
    ;; Only creator can remove
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Must not be immutable
    (asserts! (not (get is-immutable split-data)) err-unauthorized)
    
    ;; Transfer any remaining claimable balance before removal
    (if (> claimable u0)
      (try! (as-contract (stx-transfer? claimable tx-sender recipient)))
      true
    )
    
    ;; Deactivate recipient
    (map-set split-recipients
      { split-id: split-id, recipient: recipient }
      (merge recipient-data {
        is-active: false,
        percentage: u0
      })
    )
    
    (ok true)
  )
)

;; Pause split (creator only)
(define-public (pause-split (split-id uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
    )
    ;; Only creator can pause
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Update status
    (map-set splits
      { split-id: split-id }
      (merge split-data { status: status-paused })
    )
    
    (ok true)
  )
)

;; Resume split (creator only)
(define-public (resume-split (split-id uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
    )
    ;; Only creator can resume
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Update status
    (map-set splits
      { split-id: split-id }
      (merge split-data { status: status-active })
    )
    
    (ok true)
  )
)

;; Close split permanently (creator only)
(define-public (close-split (split-id uint))
  (let
    (
      (split-data (unwrap! (map-get? splits { split-id: split-id }) err-not-found))
    )
    ;; Only creator can close
    (asserts! (is-eq tx-sender (get creator split-data)) err-unauthorized)
    
    ;; Update status
    (map-set splits
      { split-id: split-id }
      (merge split-data { status: status-closed })
    )
    
    (ok true)
  )
)

;; Update max recipients (contract owner only)
(define-public (update-max-recipients (new-max uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-max u0) err-invalid-input)
    (var-set max-recipients new-max)
    (ok true)
  )
)