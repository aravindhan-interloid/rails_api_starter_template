# Adding multi-tenancy

This template is **deliberately single-tenant**. This document explains how to introduce
organizations (tenants) without redesigning it. It is a guide, not a feature — no tenancy
code ships in the template.

## 1. Why it is not built in

The right tenancy model is product-specific, and the wrong choice is expensive to reverse
once data exists. The three common shapes trade isolation against operational cost:

| Shape | Isolation | Cost |
|-------|-----------|------|
| **Shared schema** (`organization_id` column) | Logical, enforced in app code | Lowest — one DB, one migration path |
| **Schema-per-tenant** (Postgres schemas) | Strong | Per-tenant migrations; connection switching |
| **Database-per-tenant** | Strongest | Highest — N databases to provision, migrate, back up |

Baking one in would force that decision on every consumer of the template. Leaving it out
keeps the choice where it belongs — with the product.

## 2. Recommended approach for this template

**Shared schema with an `organization_id` column** on every tenant-owned table, plus
**explicit scoping** at the query layer.

Do **not** reach for `default_scope`. It is easy to bypass (`unscoped`, direct SQL,
association loads), surprises you during joins and in background jobs where there is no
"current" tenant, and silently leaks when a code path forgets it is active. Prefer scoping
that is visible at every call site — Pundit policy scopes (below) make that the default.

## 3. Where the tenant comes from

Resolve the tenant from a **signed JWT claim**, not a request header.

Add an `org` claim to the access token when it is minted, in
[`app/services/jwt_service.rb`](../app/services/jwt_service.rb) → `encode_access`:

```ruby
def self.encode_access(user)
  now = Time.current.to_i
  JWT.encode({
    sub: user.id,
    org: user.organization_id,   # tenant claim
    jti: SecureRandom.uuid,
    iat: now,
    exp: ACCESS_TTL.from_now.to_i,
    iss: ISSUER,
    aud: AUDIENCE,
    type: "access"
  }, secret, ALGORITHM)
end
```

Then resolve it in [`app/controllers/concerns/authenticatable.rb`](../app/controllers/concerns/authenticatable.rb),
alongside where `@current_user` is set from the decoded payload:

```ruby
@current_organization = Organization.find_by(id: payload["org"])
```

```ruby
def current_organization = @current_organization
```

**Why a claim beats a header:** a header (`X-Org-Id`) is client-controlled — any
authenticated user could set it to another tenant's id and read across the boundary. A JWT
claim is signed at login and tamper-evident, so the tenant a request runs under is fixed by
the token, not by whatever the client sends.

## 4. Enforcement point

Enforce tenancy in **Pundit policy scopes**, which this template already wires up:

- `app/controllers/api/v1/base_controller.rb` already defines `pundit_user = current_user`.
  Extend the context so policies can see the tenant — Pundit accepts a struct as the user:

  ```ruby
  # base_controller.rb
  def pundit_user = UserContext.new(current_user, current_organization)
  ```

  (`UserContext = Struct.new(:user, :organization)`; update policies to read
  `user.user` / `user.organization`.)

- Filter every `Scope` by the tenant:

  ```ruby
  class WidgetPolicy < ApplicationPolicy
    class Scope < ApplicationPolicy::Scope
      def resolve = scope.where(organization_id: user.organization.id)
    end
  end
  ```

The template's `after_action :verify_policy_scoped` on `index` actions already **guarantees**
every collection endpoint goes through a policy scope — which is exactly the hook tenancy
needs. Route all reads through `policy_scope(...)` (never a bare `.where`) and the scope
becomes the single, enforced choke point for tenant isolation.

## 5. RBAC interaction

Decide whether roles are **global** or **per-organization**:

- **Global roles** (a user is an `admin` everywhere): no schema change to `user_roles`.
- **Per-org roles** (a user is `admin` in org A, `member` in org B): add `organization_id`
  to `user_roles`, and change the uniqueness index from `(user_id, role_id)` to
  `(user_id, role_id, organization_id)`. `User#role?`/`permission?` must then take the
  current organization into account.

Most B2B products want per-org roles. Choose before you have data — migrating role
assignments later is painful.

## 6. Migration checklist

1. Create the `organizations` table.
2. Add `organization_id` (+ FK) to every tenant-owned table.
3. Add composite indexes leading with `organization_id` (e.g. `(organization_id, created_at)`)
   so tenant-scoped queries stay index-covered.
4. **Backfill** `organization_id` on existing rows (assign to a default org).
5. Only then add `NOT NULL` on the column — never before the backfill completes.
6. If roles are per-org, migrate `user_roles` (step 5 in RBAC) in the same pass.

## 7. The main risk

A single query that forgets tenant scoping leaks another tenant's data — the failure is
silent and only surfaces in an incident. Mitigate with:

- **Policy scopes everywhere** — never a bare `.where` on a tenant-owned model in a
  controller; always `policy_scope`.
- **A cross-tenant spec per tenant-owned resource**: create a record in org B, authenticate
  as a user in org A, and assert org A **cannot** read, update, or delete org B's record
  (index, show, update, destroy). These specs are the regression net that catches a scope
  someone forgot to add.
