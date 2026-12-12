# 5. Hybrid egress: endpoints for AWS, NAT for everything else

- **Status:** accepted
- **Date:** 2026-12-02

## Context

Nodes in private subnets need to reach two very different things: AWS APIs
(STS, ECR, KMS, Secrets Manager...) and the public internet (Helm charts on
GitHub Pages, images on quay.io and Docker Hub, later email and payment APIs).

## Options considered

1. **NAT only.** Cheap and simple, which is why dev does it. But the calls that
   carry identity, secrets and keys go out over the internet path, and there's
   nowhere to attach a policy to them.
2. **Endpoints only, no NAT.** Needs ECR pull-through caches for every
   third-party image and a domain-allowlist firewall. That's the right end state
   for a regulated workload, and too much for this one right now.
3. **Both.** AWS traffic goes through endpoints and the rest goes through NAT.

## Decision

Option 3. Prod (us-east-1) runs both:

- **14 interface endpoints**, one per AWS service the cluster calls. Private
  DNS is on, so `sts.us-east-1.amazonaws.com` resolves to the endpoint and no
  client changes anything.
- **The S3 gateway endpoint** (free), with a policy allowing only this account's
  buckets plus the AWS-owned ones ECR and Amazon Linux need.
- **NAT, one per AZ**, for whatever isn't AWS. Anything without an endpoint
  falls through to the default route.

The dev VPC uses NAT only, so the cost difference is visible. The us-west-2
standby has neither until failover (see `docs/dr/strategy.md`).

## Consequences

- About $0.42/hour for the endpoints (14 × 3 AZs), roughly $307/month if left on.
  Large companies bring that down by sharing one set of endpoints from a central
  networking account across many VPCs via Transit Gateway. That's the Phase 5
  multi-account move.
- Interface endpoint policies are still AWS's default. See `known-gaps.md`.
- NAT is still an open path to the internet. The next step is AWS Network
  Firewall with a domain allowlist in front of it, so pods can only reach
  registries and APIs that are named on purpose.

## Verification

`modules/network/tests/network.tftest.hcl`: endpoints get private DNS and
HTTPS-only access, the S3 policy is locked to this account and still allows
ECR layers, and the standby has no NAT or default route. Once prod is applied:
`nslookup sts.us-east-1.amazonaws.com` from a pod should return a 10.x address.
