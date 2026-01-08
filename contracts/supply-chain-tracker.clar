;; Farm-to-Table Supply Chain Tracker Smart Contract
;; Enables transparent tracking of agricultural products from farm to consumer

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-product-not-found (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-invalid-checkpoint (err u105))
(define-constant err-not-registered (err u106))
(define-constant err-already-certified (err u107))
(define-constant err-invalid-quantity (err u108))
(define-constant err-product-recalled (err u109))
(define-constant err-expired (err u110))
(define-constant err-checkpoint-limit (err u111))

;; Product lifecycle status
(define-constant status-harvested u1)
(define-constant status-processing u2)
(define-constant status-in-transit u3)
(define-constant status-at-distributor u4)
(define-constant status-at-retailer u5)
(define-constant status-sold u6)
(define-constant status-recalled u7)

;; Stakeholder roles
(define-constant role-farmer u1)
(define-constant role-processor u2)
(define-constant role-distributor u3)
(define-constant role-retailer u4)
(define-constant role-inspector u5)

;; Data Variables
(define-data-var product-counter uint u0)
(define-data-var checkpoint-counter uint u0)
(define-data-var certification-counter uint u0)
(define-data-var stakeholder-counter uint u0)

;; Data Maps

;; Product registry with comprehensive metadata
(define-map products
  { product-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    producer: principal,
    origin-location: (string-ascii 200),
    harvest-date: uint,
    quantity: uint,
    unit: (string-ascii 20),
    current-status: uint,
    current-handler: principal,
    is-certified: bool,
    is-recalled: bool,
    expiration-date: uint,
    created-at: uint,
    checkpoint-count: uint
  }
)

;; Supply chain checkpoints tracking each stage
(define-map checkpoints
  { checkpoint-id: uint }
  {
    product-id: uint,
    stage: uint,
    handler: principal,
    location: (string-ascii 200),
    description: (string-ascii 500),
    temperature: (optional int),
    humidity: (optional uint),
    timestamp: uint,
    verified: bool
  }
)

;; Product checkpoint mapping for efficient lookups
(define-map product-checkpoints
  { product-id: uint, sequence: uint }
  { checkpoint-id: uint }
)

;; Quality certifications and inspections
(define-map certifications
  { certification-id: uint }
  {
    product-id: uint,
    inspector: principal,
    certification-type: (string-ascii 100),
    passed: bool,
    notes: (string-ascii 500),
    timestamp: uint
  }
)

;; Stakeholder registration and roles
(define-map stakeholders
  { address: principal }
  {
    stakeholder-id: uint,
    role: uint,
    organization: (string-ascii 200),
    is-active: bool,
    registered-at: uint,
    reputation-score: uint
  }
)

;; Product ownership and custody tracking
(define-map custody-records
  { product-id: uint, custody-sequence: uint }
  {
    previous-handler: principal,
    new-handler: principal,
    transfer-timestamp: uint,
    transfer-location: (string-ascii 200),
    notes: (string-ascii 300)
  }
)

;; Product batch associations
(define-map batch-products
  { batch-id: (string-ascii 50), product-id: uint }
  { is-member: bool }
)

;; Recall tracking
(define-map recall-records
  { product-id: uint }
  {
    reason: (string-ascii 500),
    recalled-by: principal,
    recall-date: uint,
    affected-quantity: uint
  }
)

;; Read-only functions

;; Get complete product information
(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get checkpoint details
(define-read-only (get-checkpoint (checkpoint-id uint))
  (map-get? checkpoints { checkpoint-id: checkpoint-id })
)

;; Get specific checkpoint for a product by sequence
(define-read-only (get-product-checkpoint (product-id uint) (sequence uint))
  (match (map-get? product-checkpoints { product-id: product-id, sequence: sequence })
    checkpoint-data (map-get? checkpoints { checkpoint-id: (get checkpoint-id checkpoint-data) })
    none
  )
)

;; Get certification details
(define-read-only (get-certification (certification-id uint))
  (map-get? certifications { certification-id: certification-id })
)

;; Get stakeholder information
(define-read-only (get-stakeholder (address principal))
  (map-get? stakeholders { address: address })
)

;; Get recall information
(define-read-only (get-recall-info (product-id uint))
  (map-get? recall-records { product-id: product-id })
)

;; Check if product is in a batch
(define-read-only (is-in-batch (batch-id (string-ascii 50)) (product-id uint))
  (default-to false (get is-member (map-get? batch-products { batch-id: batch-id, product-id: product-id })))
)

;; Get current product counter
(define-read-only (get-product-count)
  (ok (var-get product-counter))
)

;; Get checkpoint counter
(define-read-only (get-checkpoint-count)
  (ok (var-get checkpoint-counter))
)

;; Verify if address is authorized stakeholder
(define-read-only (is-authorized-stakeholder (address principal))
  (match (map-get? stakeholders { address: address })
    stakeholder (ok (get is-active stakeholder))
    (ok false)
  )
)

;; Check if product is expired
(define-read-only (is-product-expired (product-id uint))
  (match (map-get? products { product-id: product-id })
    product (ok (> burn-block-height (get expiration-date product)))
    err-product-not-found
  )
)

;; Public functions

;; Register a new stakeholder
(define-public (register-stakeholder (role uint) (organization (string-ascii 200)))
  (let
    (
      (stakeholder-id (+ (var-get stakeholder-counter) u1))
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? stakeholders { address: caller })) err-already-exists)
    (asserts! (and (>= role u1) (<= role u5)) err-not-authorized)
    
    (map-set stakeholders
      { address: caller }
      {
        stakeholder-id: stakeholder-id,
        role: role,
        organization: organization,
        is-active: true,
        registered-at: stacks-block-height,
        reputation-score: u100
      }
    )
    (var-set stakeholder-counter stakeholder-id)
    (ok stakeholder-id)
  )
)

;; Register a new product (farmers only)
(define-public (register-product
  (name (string-ascii 100))
  (description (string-ascii 500))
  (origin-location (string-ascii 200))
  (quantity uint)
  (unit (string-ascii 20))
  (expiration-blocks uint)
)
  (let
    (
      (product-id (+ (var-get product-counter) u1))
      (caller tx-sender)
      (stakeholder-info (unwrap! (map-get? stakeholders { address: caller }) err-not-registered))
    )
    (asserts! (is-eq (get role stakeholder-info) role-farmer) err-not-authorized)
    (asserts! (get is-active stakeholder-info) err-not-authorized)
    (asserts! (> quantity u0) err-invalid-quantity)
    
    (map-set products
      { product-id: product-id }
      {
        name: name,
        description: description,
        producer: caller,
        origin-location: origin-location,
        harvest-date: stacks-block-height,
        quantity: quantity,
        unit: unit,
        current-status: status-harvested,
        current-handler: caller,
        is-certified: false,
        is-recalled: false,
        expiration-date: (+ stacks-block-height expiration-blocks),
        created-at: stacks-block-height,
        checkpoint-count: u0
      }
    )
    
    (var-set product-counter product-id)
    (ok product-id)
  )
)

;; Add a supply chain checkpoint
(define-public (add-checkpoint
  (product-id uint)
  (stage uint)
  (location (string-ascii 200))
  (description (string-ascii 500))
  (temperature (optional int))
  (humidity (optional uint))
)
  (let
    (
      (checkpoint-id (+ (var-get checkpoint-counter) u1))
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
      (stakeholder-info (unwrap! (map-get? stakeholders { address: caller }) err-not-registered))
      (current-checkpoint-count (get checkpoint-count product))
    )
    (asserts! (get is-active stakeholder-info) err-not-authorized)
    (asserts! (not (get is-recalled product)) err-product-recalled)
    (asserts! (<= stacks-block-height (get expiration-date product)) err-expired)
    (asserts! (and (>= stage u1) (<= stage u7)) err-invalid-status)
    (asserts! (< current-checkpoint-count u100) err-checkpoint-limit)
    
    (map-set checkpoints
      { checkpoint-id: checkpoint-id }
      {
        product-id: product-id,
        stage: stage,
        handler: caller,
        location: location,
        description: description,
        temperature: temperature,
        humidity: humidity,
        timestamp: stacks-block-height,
        verified: false
      }
    )
    
    (map-set product-checkpoints
      { product-id: product-id, sequence: current-checkpoint-count }
      { checkpoint-id: checkpoint-id }
    )
    
    (map-set products
      { product-id: product-id }
      (merge product {
        current-status: stage,
        current-handler: caller,
        checkpoint-count: (+ current-checkpoint-count u1)
      })
    )
    
    (var-set checkpoint-counter checkpoint-id)
    (ok checkpoint-id)
  )
)

;; Transfer custody of a product
(define-public (transfer-custody
  (product-id uint)
  (new-handler principal)
  (transfer-location (string-ascii 200))
  (notes (string-ascii 300))
)
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
      (custody-sequence (get checkpoint-count product))
    )
    (asserts! (is-eq caller (get current-handler product)) err-not-authorized)
    (asserts! (not (get is-recalled product)) err-product-recalled)
    (asserts! (is-some (map-get? stakeholders { address: new-handler })) err-not-registered)
    
    (map-set custody-records
      { product-id: product-id, custody-sequence: custody-sequence }
      {
        previous-handler: caller,
        new-handler: new-handler,
        transfer-timestamp: stacks-block-height,
        transfer-location: transfer-location,
        notes: notes
      }
    )
    
    (map-set products
      { product-id: product-id }
      (merge product { current-handler: new-handler })
    )
    
    (ok true)
  )
)

;; Certify a product (inspectors only)
(define-public (certify-product
  (product-id uint)
  (certification-type (string-ascii 100))
  (passed bool)
  (notes (string-ascii 500))
)
  (let
    (
      (certification-id (+ (var-get certification-counter) u1))
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
      (stakeholder-info (unwrap! (map-get? stakeholders { address: caller }) err-not-registered))
    )
    (asserts! (is-eq (get role stakeholder-info) role-inspector) err-not-authorized)
    (asserts! (get is-active stakeholder-info) err-not-authorized)
    (asserts! (not (get is-recalled product)) err-product-recalled)
    
    (map-set certifications
      { certification-id: certification-id }
      {
        product-id: product-id,
        inspector: caller,
        certification-type: certification-type,
        passed: passed,
        notes: notes,
        timestamp: stacks-block-height
      }
    )
    
    (if passed
      (map-set products
        { product-id: product-id }
        (merge product { is-certified: true })
      )
      true
    )
    
    (var-set certification-counter certification-id)
    (ok certification-id)
  )
)

;; Update product status
(define-public (update-status (product-id uint) (new-status uint))
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
    )
    (asserts! (is-eq caller (get current-handler product)) err-not-authorized)
    (asserts! (not (get is-recalled product)) err-product-recalled)
    (asserts! (and (>= new-status u1) (<= new-status u7)) err-invalid-status)
    
    (map-set products
      { product-id: product-id }
      (merge product { current-status: new-status })
    )
    (ok true)
  )
)

;; Add product to batch
(define-public (add-to-batch (batch-id (string-ascii 50)) (product-id uint))
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
    )
    (asserts! (is-eq caller (get producer product)) err-not-authorized)
    
    (map-set batch-products
      { batch-id: batch-id, product-id: product-id }
      { is-member: true }
    )
    (ok true)
  )
)

;; Recall a product (contract owner or producer only)
(define-public (recall-product
  (product-id uint)
  (reason (string-ascii 500))
  (affected-quantity uint)
)
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products { product-id: product-id }) err-product-not-found))
    )
    (asserts! (or (is-eq caller contract-owner) (is-eq caller (get producer product))) err-not-authorized)
    (asserts! (not (get is-recalled product)) err-already-exists)
    
    (map-set recall-records
      { product-id: product-id }
      {
        reason: reason,
        recalled-by: caller,
        recall-date: stacks-block-height,
        affected-quantity: affected-quantity
      }
    )
    
    (map-set products
      { product-id: product-id }
      (merge product {
        is-recalled: true,
        current-status: status-recalled
      })
    )
    
    (ok true)
  )
)

;; Verify checkpoint (inspectors only)
(define-public (verify-checkpoint (checkpoint-id uint))
  (let
    (
      (caller tx-sender)
      (checkpoint (unwrap! (map-get? checkpoints { checkpoint-id: checkpoint-id }) err-invalid-checkpoint))
      (stakeholder-info (unwrap! (map-get? stakeholders { address: caller }) err-not-registered))
    )
    (asserts! (is-eq (get role stakeholder-info) role-inspector) err-not-authorized)
    (asserts! (get is-active stakeholder-info) err-not-authorized)
    
    (map-set checkpoints
      { checkpoint-id: checkpoint-id }
      (merge checkpoint { verified: true })
    )
    (ok true)
  )
)

;; Update stakeholder reputation (contract owner only)
(define-public (update-reputation (address principal) (new-score uint))
  (let
    (
      (caller tx-sender)
      (stakeholder-info (unwrap! (map-get? stakeholders { address: address }) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    (asserts! (<= new-score u100) err-invalid-status)
    
    (map-set stakeholders
      { address: address }
      (merge stakeholder-info { reputation-score: new-score })
    )
    (ok true)
  )
)

;; Deactivate stakeholder (contract owner only)
(define-public (deactivate-stakeholder (address principal))
  (let
    (
      (caller tx-sender)
      (stakeholder-info (unwrap! (map-get? stakeholders { address: address }) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    
    (map-set stakeholders
      { address: address }
      (merge stakeholder-info { is-active: false })
    )
    (ok true)
  )
)

;; Reactivate stakeholder (contract owner only)
(define-public (reactivate-stakeholder (address principal))
  (let
    (
      (caller tx-sender)
      (stakeholder-info (unwrap! (map-get? stakeholders { address: address }) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    
    (map-set stakeholders
      { address: address }
      (merge stakeholder-info { is-active: true })
    )
    (ok true)
  )
)

;; title: supply-chain-tracker
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

