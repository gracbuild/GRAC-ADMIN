# Subscription Requests (Repository Management)

**Screen:** `Repository/Index?areaKey=subscription-requests`, under *Repository Management*, after Change Management.

**Migration:** `database/068_subscription_requests.sql` (+ rollback). Requires PracticeManagement `406_repository_subscription_requests.sql` to be applied first.

## Purpose

Organizations ask to subscribe to a Repository release from Practice Management (*Add Release → Subscribe from Repository*). This screen lists those requests. Control Management approves or rejects them:

- **Approve** subscribes the organization to the release. This is the same subscription Organization Setup creates.
- **Reject** needs a reason and creates nothing.

Requests are never edited or deleted.

## API (secure gateway, entity `subscription-requests`)

| Method | Route | Body | Permission |
| --- | --- | --- | --- |
| GET | `/control-management-gateway/subscription-requests?status=&search=` | — | `subscription-requests:VIEW` |
| GET | `/control-management-gateway/subscription-requests?id={id}` | — | `subscription-requests:VIEW` |
| POST | `/control-management-gateway/subscription-requests/{id}/approve` | `{ comments }` (optional) | `subscription-requests:APPROVE` |
| POST | `/control-management-gateway/subscription-requests/{id}/reject` | `{ comments }` (mandatory) | `subscription-requests:REJECT` |

**Status values:** Pending / Approved / Rejected. These come from the `reference_option` group `status-subscription-request`.

**List row fields:**
- `Id`, `Organization`, `OrganizationCode`
- `Release`, `ReleaseCode`, `Publisher`, `ReleaseVersion`, `ReleaseStatus`
- `RequestedBy`, `RequestDate`
- `Status`, `DecidedBy`, `DecisionDate`, `DecisionRemark`, `SubscriptionId`

## Routing

`RegulatoryRepositoryService` sends the entity to two thin dispatchers, the same split as SLA Master and Time Zone Master:

- `dbo.cm_get_subscription_request` calls `grac_practice.sp_repository_subscription_request_list` and adds the decider's `cm_user.user_name`.
- `dbo.cm_manage_subscription_request` accepts APPROVE / REJECT only. It calls `grac_practice.sp_repository_subscription_request_decide`.

The request table and the approve / reject rules are owned by Practice Management, which owns organization subscriptions. See PracticeManagement `docs/repository-subscription-requests.md`.

**Error codes 51410–51417** are mapped to messages in `RegulatoryRepositoryService`.

## Permissions

| Role | View | Approve / Reject |
| --- | --- | --- |
| CM_ADMIN | ✔ | ✔ |
| CM_APPROVER | ✔ | ✔ |
| CM_REVIEWER | ✔ | — |
| CM_USER | ✔ | — |

There is no Add, Edit or Inactive on this screen.

## UI (`repository.js`)

- The 3-dots menu shows View, plus Approve and Reject while the request is **Pending**. Approve and Reject reuse the existing `approve()` / `checkerAction()` prompts.
- A decided request is view-only.
- The screen is read-only: no Add button, and no Edit in the View dialog.
