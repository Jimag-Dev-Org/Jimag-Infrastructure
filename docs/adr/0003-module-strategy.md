# 3. Write modules natively, except EKS

- **Status:** accepted
- **Date:** 2026-09-10

## Context

Every module could wrap an equivalent from `terraform-aws-modules`. Those modules
are among the most-used Terraform code in existence and are used at serious scale
in production, so reaching for them is a defensible default.

The counter-pressure is that they are large, do considerably more than this
platform needs, and their abstractions leak. Upgrades have real cost — the EKS
module's v19→v20 access-entry migration and v20→v21 variable renames were both
disruptive. And a module you have not read is a module you cannot debug at 3am.

## Options considered

**Wrap community modules everywhere.** Fastest to build, least code to maintain,
most conventional. Rejected because it puts most of the infrastructure behind an
abstraction whose source you would have to read to explain.

**Write everything natively, including EKS.** Maximum ownership. Rejected: the
EKS module handles node bootstrap userdata (which differs between AL2 and
AL2023), launch templates, addon ordering, control-plane-to-node security group
rules, and the OIDC provider. That is roughly 600 lines to own forever, and the
failure mode — a node that will not join the cluster — is slow and expensive to
diagnose.

**Native everywhere except EKS.** Chosen.

## Decision

| Module | Implementation |
|---|---|
| `network` | native — VPC, subnets, NAT, routing, endpoints, flow logs |
| `data` | native — RDS, S3, SSM; composes our own `ecr-repo` |
| `kms`, `identity`, `dns-cert`, `ecr-repo` | native |
| `platform` | wraps `terraform-aws-modules/eks`, pinned `~> 21.0` |
| `gitops` | native — two Helm releases |

The dividing line is whether the hidden detail is large enough to be worth
deferring. A VPC is about ten resource types and every one is comprehensible; the
community module saves typing, not thinking, and it obscures the two decisions
that actually matter (how addresses are carved up, where NAT gateways live). An
EKS cluster is not in that category.

Where we wrap, our module is still the composition layer: it encodes naming,
tagging, the permissions boundary, and security defaults, so a root cannot
accidentally create an untagged or unbounded resource. Roots call our modules;
only our modules call upstream ones.

## Consequences

- More code to maintain than wrapping everything, and more of our own bugs.
  Mitigated by 46 credential-free tests asserting security defaults and rejecting
  unsafe inputs.
- The EKS module's upgrade cost is inherited. It is pinned to `~> 21.0`, and a
  major bump is a deliberate piece of work, not a routine `init -upgrade`.
- Two idioms coexist in one repository. The README states which is which so the
  inconsistency is visible and explained rather than looking accidental.

## Verification

`make test` — 46 tests, no credentials. Each module asserts its security defaults
and that required variables fail loudly when omitted or malformed.
