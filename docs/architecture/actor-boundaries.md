# Actor and Portal boundaries

The V1 API remains a single client-neutral contract. Routes such as `POST /api/v1/reservations` do not encode Portal context; the API controller resolves already-authenticated identity objects through `Principals::Resolver` and passes the resulting principal to an application service.

## Current reservation creation flow

`Reservations::Dispatch` is the generic reservation entry point. It requires a resolved principal and raises `Reservations::Dispatch::MissingPrincipal` rather than treating a missing identity as anonymous authority. It dispatches customer and guest principals to `Reservations::Customer::*` use cases; staff principals dispatch to `Reservations::Staff::Create`, which intentionally raises `Reservations::Staff::Create::NotImplemented` until staff reservation operations are designed. Seatwise admin principals are recognized as an extension point by the resolver but have no reservation operation.

The resolver is deliberately a pure value resolver: it receives identity objects from the caller, permits at most one principal, and does not inspect headers, cookies, sessions, request parameters, or identity-provider claims. Authentication and provisioning remain separate concerns. The current API supplies only its existing verified Customer and Guest identities. The Staff PORO does not imply that staff identity, membership, permissions, or reservation creation exists.

`Reservations::Customer::Create`, `Index`, `Show`, and `Cancel` own customer/guest reservation use cases as separate operations. The controller remains responsible for HTTP authentication/scope checks, ownership/policy checks, request parameter filtering, and JSON rendering. Shared hold-expiry and payment lifecycle behavior remains in its existing services. Listing and detail lookup currently require a Customer principal; cancellation supports the authenticated Customer or Guest principal after the controller's resource authorization succeeds.

## Portal boundaries

Existing customer Portal routes retain their public paths and route helpers while resolving to `Portal::Customer` controllers and `portal/customer/*` views. The shared Portal layout and actor-neutral design-system helpers remain outside the actor namespaces.

The design-system gallery and OAuth authorization start/callback are Portal-wide infrastructure and live outside the customer namespace; customer account reservation rendering remains customer-specific. Stimulus controllers follow the same ownership boundary: reusable theme/alert controllers are under `portal/shared`, while customer workflows are under `portal/customer` and use actor-qualified Stimulus identifiers.

`GET /staff` is a clean, public staff Portal shell only. It does not authenticate a staffer, establish an account, imply authorization, or provide ticket verification. Staff onboarding and identity provisioning (including any future Entra ID tenant integration), staff permissions, and admission policy require separate design before implementation. Seatwise-admin workflows are also deferred until a concrete requirement exists.

## API boundary constraints

- V1 authentication stays explicit in `Authorization`; API controllers do not read or set cookies or Rails sessions.
- Portal sessions remain for Portal HTML and OAuth authorization only and are not API credentials.
- Customer and guest authorization behavior remains unchanged by the internal service boundary.
- Future actor support must derive identity from a trusted authentication mechanism and apply actor/resource-specific authorization; never dispatch based on a caller-supplied actor label.
