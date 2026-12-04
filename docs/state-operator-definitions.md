# GRAC State obligation: operator definitions

Status: adopted convention, 2026-11-19. GRAC stores the State operator as free text (Obligation Master screen and `obligation_state_rule.operator`). Nothing in Control Management or Practice Management evaluates it. This document is the rule set for writing State obligations so they are consistent. It matches the ISO 27002 catalogue already loaded (17 x `>=`, 2 x `<=`).

## How a State rule reads

`attribute operator value [unit]`, plus an optional tolerance. Read as: "it must always be true that the attribute is (operator) value". Example: `identity.days_since_last_use <= 90 days`.

| Field | Max | Rule |
|---|---|---|
| attribute | 250 | What is measured. Use `object.property`, lower case, words joined with `_`, e.g. `password.min_length`. A short qualifier in brackets is allowed, e.g. `identity.days_since_last_use (enabled, non-exempt)`. |
| operator | 30 | Exactly one symbol or keyword from the table below. |
| value | 500 | The threshold or expected value, in the form the operator requires. |
| unit | 50 | Required when the value is a number, e.g. `%`, `days`, `hours`, `characters`, `count`. Leave blank otherwise. |
| tolerance | 200 | Optional. An allowed deviation in plain words, e.g. `5 days grace for leave`. Leave blank when there is none. |

## Operators

| Operator | Meaning: compliant when | Value form | Unit | Example |
|---|---|---|---|---|
| `>=` | measured value is at least the value | number | required | `backup.success_rate >= 99 %` |
| `<=` | measured value is at most the value | number | required | `identity.days_since_last_use <= 90 days` |
| `=` | measured value equals the value exactly | number, `true` / `false`, or a single term | if a number | `mfa.enabled_for_admins = true` |
| `!=` | measured value is anything except the value | number, `true` / `false`, or a single term | if a number | `default_account.password_state != unchanged` |
| `in` | measured value is one of the listed values | list separated by `\|` | blank | `data_at_rest.encryption in AES-256\|AES-192` |
| `not in` | measured value is none of the listed values | list separated by `\|` | blank | `tls.protocol_version not in SSL3\|TLS1.0\|TLS1.1` |
| `contains` | the measured set includes every listed item | item, or list separated by `\|` | blank | `policy_register.topics contains access control\|backup\|cryptography` |
| `exists` | the thing exists, is in force and is current | `true` | blank | `information_security_policy.approved exists true` |

## Rules

1. Use only the eight operators above, spelled exactly as shown (lower case for `in`, `not in`, `contains`, `exists`).
2. Choose the operator that makes the compliant state true. Write `uptime >= 99.9 %`, not `downtime < 0.1 %`.
3. Strict `>` and `<` are not used: express them as `>=` / `<=` with the adjusted value (`> 8` becomes `>= 9` for whole numbers).
4. Percentages are written as numbers with unit `%` (`100`, not `100%`).
5. One condition per State obligation. Two conditions (e.g. a minimum length and a complexity rule) are two State obligations.
6. If a requirement is about doing something, not about a condition being true, it is an Execution obligation. If it is triggered by a People or Asset event, it is an Event Response. If it must never happen, it is a Constraint.
