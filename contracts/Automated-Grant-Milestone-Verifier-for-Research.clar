(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_PARAMS (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_MILESTONE_NOT_VERIFIED (err u105))
(define-constant ERR_GRANT_COMPLETED (err u106))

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
