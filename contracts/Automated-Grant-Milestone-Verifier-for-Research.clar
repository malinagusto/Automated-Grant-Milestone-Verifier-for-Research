(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_PARAMS (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_MILESTONE_NOT_VERIFIED (err u105))
(define-constant ERR_GRANT_COMPLETED (err u106))

(define-constant ERR_NO_EVIDENCE_SUBMITTED (err u107))
(define-constant ERR_DISPUTE_ALREADY_EXISTS (err u108))
(define-constant ERR_DISPUTE_NOT_FOUND (err u109))
(define-constant ERR_DISPUTE_ALREADY_RESOLVED (err u110))

(define-map grants
  { grant-id: uint }
  {
    researcher: principal,
    total-amount: uint,
    released-amount: uint,
    milestone-count: uint,
    completed-milestones: uint,
    created-at: uint,
    is-active: bool
  }
)

(define-map milestones
  { grant-id: uint, milestone-id: uint }
  {
    description: (string-utf8 500),
    required-amount: uint,
    evidence-type: (string-ascii 20),
    evidence-hash: (optional (string-ascii 64)),
    is-verified: bool,
    verified-at: (optional uint),
    verifier: (optional principal)
  }
)

(define-map verifiers
  { verifier: principal }
  { is-authorized: bool }
)

(define-data-var grant-counter uint u0)
(define-data-var contract-balance uint u0)

(define-public (initialize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set verifiers { verifier: verifier } { is-authorized: true })
    (ok true)
  )
)

(define-public (create-grant 
  (researcher principal) 
  (total-amount uint)
  (milestone-count uint)
)
  (let 
    (
      (grant-id (+ (var-get grant-counter) u1))
    )
    (asserts! (> total-amount u0) ERR_INVALID_PARAMS)
    (asserts! (> milestone-count u0) ERR_INVALID_PARAMS)
    (asserts! (<= milestone-count u10) ERR_INVALID_PARAMS)
    (asserts! (>= (stx-get-balance tx-sender) total-amount) ERR_INSUFFICIENT_FUNDS)
    
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    (var-set contract-balance (+ (var-get contract-balance) total-amount))
    
    (map-set grants 
      { grant-id: grant-id }
      {
        researcher: researcher,
        total-amount: total-amount,
        released-amount: u0,
        milestone-count: milestone-count,
        completed-milestones: u0,
        created-at: stacks-block-height,
        is-active: true
      }
    )
    
    (var-set grant-counter grant-id)
    (ok grant-id)
  )
)

(define-public (add-milestone
  (grant-id uint)
  (milestone-id uint)
  (description (string-utf8 500))
  (required-amount uint)
  (evidence-type (string-ascii 20))
)
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (< milestone-id (get milestone-count grant)) ERR_INVALID_PARAMS)
    (asserts! (is-none (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id })) ERR_ALREADY_EXISTS)
    
    (map-set milestones
      { grant-id: grant-id, milestone-id: milestone-id }
      {
        description: description,
        required-amount: required-amount,
        evidence-type: evidence-type,
        evidence-hash: none,
        is-verified: false,
        verified-at: none,
        verifier: none
      }
    )
    (ok true)
  )
)

(define-public (submit-evidence (grant-id uint) (milestone-id uint) (evidence-hash (string-ascii 64)))
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
      (milestone (unwrap! (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get researcher grant)) ERR_UNAUTHORIZED)
    (asserts! (get is-active grant) ERR_GRANT_COMPLETED)
    (asserts! (not (get is-verified milestone)) ERR_ALREADY_EXISTS)
    
    (map-set milestones
      { grant-id: grant-id, milestone-id: milestone-id }
      (merge milestone { evidence-hash: (some evidence-hash) })
    )
    (ok true)
  )
)

(define-public (verify-milestone (grant-id uint) (milestone-id uint))
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
      (milestone (unwrap! (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id }) ERR_NOT_FOUND))
      (verifier-data (unwrap! (map-get? verifiers { verifier: tx-sender }) ERR_UNAUTHORIZED))
    )
    (asserts! (get is-authorized verifier-data) ERR_UNAUTHORIZED)
    (asserts! (get is-active grant) ERR_GRANT_COMPLETED)
    (asserts! (is-some (get evidence-hash milestone)) ERR_MILESTONE_NOT_VERIFIED)
    (asserts! (not (get is-verified milestone)) ERR_ALREADY_EXISTS)
    
    (map-set milestones
      { grant-id: grant-id, milestone-id: milestone-id }
      (merge milestone {
        is-verified: true,
        verified-at: (some stacks-block-height),
        verifier: (some tx-sender)
      })
    )
    
    (try! (release-milestone-funds grant-id milestone-id))
    (ok true)
  )
)

(define-private (release-milestone-funds (grant-id uint) (milestone-id uint))
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
      (milestone (unwrap! (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id }) ERR_NOT_FOUND))
      (release-amount (get required-amount milestone))
      (new-released (+ (get released-amount grant) release-amount))
      (new-completed (+ (get completed-milestones grant) u1))
    )
    
    (try! (as-contract (stx-transfer? release-amount tx-sender (get researcher grant))))
    (var-set contract-balance (- (var-get contract-balance) release-amount))
    
    (map-set grants
      { grant-id: grant-id }
      (merge grant {
        released-amount: new-released,
        completed-milestones: new-completed,
        is-active: (not (is-eq new-completed (get milestone-count grant)))
      })
    )
    (ok true)
  )
)

(define-read-only (get-grant (grant-id uint))
  (map-get? grants { grant-id: grant-id })
)

(define-read-only (get-milestone (grant-id uint) (milestone-id uint))
  (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id })
)

(define-read-only (get-grant-progress (grant-id uint))
  (let
    (
      (grant-opt (map-get? grants { grant-id: grant-id }))
    )
    (match grant-opt
      grant {
        total-milestones: (get milestone-count grant),
        completed-milestones: (get completed-milestones grant),
        progress-percentage: (if (> (get milestone-count grant) u0)
                               (/ (* (get completed-milestones grant) u100) (get milestone-count grant))
                               u0),
        funds-released: (get released-amount grant),
        total-funds: (get total-amount grant)
      }
      { total-milestones: u0, completed-milestones: u0, progress-percentage: u0, funds-released: u0, total-funds: u0 }
    )
  )
)

(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (get is-authorized (map-get? verifiers { verifier: verifier })))
)

(define-read-only (get-contract-balance)
  (var-get contract-balance)
)

(define-read-only (get-total-grants)
  (var-get grant-counter)
)

(define-map disputes
  { dispute-id: uint }
  {
    grant-id: uint,
    milestone-id: uint,
    researcher: principal,
    reason: (string-utf8 300),
    filed-at: uint,
    is-resolved: bool,
    resolution: (optional (string-utf8 300)),
    resolved-at: (optional uint),
    outcome: (optional bool)
  }
)

(define-data-var dispute-counter uint u0)

(define-public (file-dispute 
  (grant-id uint) 
  (milestone-id uint) 
  (reason (string-utf8 300))
)
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
      (milestone (unwrap! (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id }) ERR_NOT_FOUND))
      (dispute-id (+ (var-get dispute-counter) u1))
    )
    (asserts! (is-eq tx-sender (get researcher grant)) ERR_UNAUTHORIZED)
    (asserts! (is-some (get evidence-hash milestone)) ERR_NO_EVIDENCE_SUBMITTED)
    (asserts! (not (get is-verified milestone)) ERR_ALREADY_EXISTS)
    
    (map-set disputes
      { dispute-id: dispute-id }
      {
        grant-id: grant-id,
        milestone-id: milestone-id,
        researcher: (get researcher grant),
        reason: reason,
        filed-at: stacks-block-height,
        is-resolved: false,
        resolution: none,
        resolved-at: none,
        outcome: none
      }
    )
    
    (var-set dispute-counter dispute-id)
    (ok dispute-id)
  )
)

(define-public (resolve-dispute 
  (dispute-id uint) 
  (approve bool) 
  (resolution (string-utf8 300))
)
  (let
    (
      (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) ERR_DISPUTE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (get is-resolved dispute)) ERR_DISPUTE_ALREADY_RESOLVED)
    
    (map-set disputes
      { dispute-id: dispute-id }
      (merge dispute {
        is-resolved: true,
        resolution: (some resolution),
        resolved-at: (some stacks-block-height),
        outcome: (some approve)
      })
    )
    
    (if approve
      (verify-milestone (get grant-id dispute) (get milestone-id dispute))
      (ok true)
    )
  )
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-total-disputes)
  (var-get dispute-counter)
)

(define-constant ERR_EXTENSION_NOT_FOUND (err u111))
(define-constant ERR_EXTENSION_ALREADY_RESOLVED (err u112))
(define-constant ERR_MILESTONE_ALREADY_VERIFIED (err u113))

(define-map extension-requests
  { extension-id: uint }
  {
    grant-id: uint,
    milestone-id: uint,
    researcher: principal,
    requested-blocks: uint,
    justification: (string-utf8 300),
    filed-at: uint,
    is-resolved: bool,
    approved: (optional bool),
    verifier-note: (optional (string-utf8 200)),
    resolved-at: (optional uint),
    resolved-by: (optional principal)
  }
)

(define-data-var extension-counter uint u0)

(define-public (request-milestone-extension
  (grant-id uint)
  (milestone-id uint)
  (requested-blocks uint)
  (justification (string-utf8 300))
)
  (let
    (
      (grant (unwrap! (map-get? grants { grant-id: grant-id }) ERR_NOT_FOUND))
      (milestone (unwrap! (map-get? milestones { grant-id: grant-id, milestone-id: milestone-id }) ERR_NOT_FOUND))
      (extension-id (+ (var-get extension-counter) u1))
    )
    (asserts! (is-eq tx-sender (get researcher grant)) ERR_UNAUTHORIZED)
    (asserts! (not (get is-verified milestone)) ERR_MILESTONE_ALREADY_VERIFIED)
    (asserts! (> requested-blocks u0) ERR_INVALID_PARAMS)
    (asserts! (<= requested-blocks u4320) ERR_INVALID_PARAMS)
    
    (map-set extension-requests
      { extension-id: extension-id }
      {
        grant-id: grant-id,
        milestone-id: milestone-id,
        researcher: (get researcher grant),
        requested-blocks: requested-blocks,
        justification: justification,
        filed-at: stacks-block-height,
        is-resolved: false,
        approved: none,
        verifier-note: none,
        resolved-at: none,
        resolved-by: none
      }
    )
    (var-set extension-counter extension-id)
    (ok extension-id)
  )
)

(define-public (resolve-extension-request
  (extension-id uint)
  (approve bool)
  (verifier-note (string-utf8 200))
)
  (let
    (
      (request (unwrap! (map-get? extension-requests { extension-id: extension-id }) ERR_EXTENSION_NOT_FOUND))
      (verifier-data (unwrap! (map-get? verifiers { verifier: tx-sender }) ERR_UNAUTHORIZED))
    )
    (asserts! (get is-authorized verifier-data) ERR_UNAUTHORIZED)
    (asserts! (not (get is-resolved request)) ERR_EXTENSION_ALREADY_RESOLVED)
    
    (map-set extension-requests
      { extension-id: extension-id }
      (merge request {
        is-resolved: true,
        approved: (some approve),
        verifier-note: (some verifier-note),
        resolved-at: (some stacks-block-height),
        resolved-by: (some tx-sender)
      })
    )
    (ok approve)
  )
)

(define-read-only (get-extension-request (extension-id uint))
  (map-get? extension-requests { extension-id: extension-id })
)

(define-read-only (get-total-extension-requests)
  (var-get extension-counter)
)