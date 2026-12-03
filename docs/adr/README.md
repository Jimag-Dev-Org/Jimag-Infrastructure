# Architecture decision records

One file per decision that was not obvious. Each records the context, the
options weighed, what was chosen, and what it costs — so that a reader six
months from now can tell the difference between a deliberate trade-off and an
accident.

| # | Decision | Status | Date |
|---|---|---|---|
| [0001](0001-split-ci-iam-roles.md) | Split the CI IAM role into plan, apply and image-push | accepted | 2026-09-08 |
| [0002](0002-secrets-never-enter-state.md) | Secrets never enter Terraform state | accepted | 2026-09-09 |
| [0003](0003-module-strategy.md) | Write modules natively, except EKS | accepted | 2026-09-10 |
| [0004](0004-plain-terraform-layered-roots.md) | Plain Terraform with layered roots, and when that stops being enough | accepted | 2026-09-11 |
| [0005](0005-hybrid-egress.md) | Hybrid egress: endpoints for AWS, NAT for everything else | accepted | 2026-12-02 |

## Writing one

Number it sequentially, date it, and use these headings: **Context**, **Options
considered**, **Decision**, **Consequences**, **Verification**. Write it in the
same change as the decision, not afterwards — the reasoning is never as clear
again as it is at the moment you make the call.

Record the consequences honestly, including the ones you dislike. An ADR that
lists only benefits is marketing, and the next engineer will discover the costs
the hard way.
