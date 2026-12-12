# 4. Plain Terraform with layered roots, and when that stops being enough

- **Status:** accepted
- **Date:** 2026-09-11

## Context

Five layers across three environment-regions produces fifteen roots whose
`main.tf` files are byte-identical. Only `backend.tf` (one line, the state key)
and `terraform.tfvars` differ.

That looks like a DRY violation, and the observation deserves a straight answer
rather than a definition argument.

DRY, as originally formulated, is about every piece of *knowledge* having one
authoritative representation. How to build a VPC lives in `modules/network`
exactly once. The fifteen root files contain no knowledge — they are bindings
that say "this environment, this module, these values."

But the maintenance cost is real: changing a layer's interface means editing
three files. Pretending otherwise would be dishonest. This is the exact
complaint that caused Gruntwork to write *Terraform: Up & Running*, name the
problem, and then build Terragrunt to solve it.

## Options considered

**Terraform workspaces.** Superficially the DRY answer: one root,
`terraform workspace select prod`. Rejected, and worth stating why, because it is
frequently recommended. All workspaces share one backend and one set of
credentials, so applying to the wrong environment is one keystroke away, and
`terraform.workspace` conditionals spread through the code. HashiCorp's own
guidance advises against workspaces for environments requiring different
credentials or permissions.

**One root per layer, environment supplied at runtime** via `-backend-config` and
`-var-file`. Collapses fifteen roots into five with no new tooling. Rejected
because the `.terraform` directory is shared between environments: a missed
`init -reconfigure` can point one environment's configuration at another's state.
A Makefile wrapper mitigates it, but the failure mode is severe and silent.

**Terragrunt.** The purpose-built answer. Each layer's module call and inputs are
declared once; per-environment files supply only the differences. `dependency`
blocks read another layer's outputs directly, replacing most of the SSM plumbing.
Rejected *for now* — see below.

**Plain Terraform with duplicated roots.** Chosen.

## Decision

Plain Terraform, fifteen roots, with duplication turned into an enforced
invariant rather than a silent risk.

`make drift` asserts that the `main.tf`, `variables.tf` and `outputs.tf` of each
layer are identical across all three environments, and `make check` runs it. If
someone edits dev's network root without editing prod's, CI fails. The
duplication is then mechanically guaranteed to be duplication — not drift
wearing duplication's clothes.

Reasons this is the right trade at this size:

- **No dependency between the team and Terraform.** Nothing extra to install,
  pin, or explain in CI.
- **Any Terraform engineer can read it.** `terraform plan` works in any folder
  with no wrapper, no DSL, and no onboarding.
- **Blast radius is already solved.** Layered roots give separate state files and
  separate locks, which was the actual goal. Terragrunt would reduce typing, not
  risk.

## The limits of this setup

Stated plainly, because a reader should be able to see that the trade-off was
understood rather than stumbled into:

1. **N-way edits.** A layer interface change means three identical edits.
   At three environments this is tolerable; at eight it is a source of error.
2. **No dependency graph.** Apply order (`network → data → platform → identity →
   gitops`) is documented and enforced by humans and CI, not by the tool.
   Terragrunt's `dependency` blocks would make it declarative.
3. **No `run-all`.** Applying an entire environment is five invocations. There is
   no single command that plans a whole environment and shows the aggregate.
4. **Cross-layer values go through SSM.** This is deliberate and portable, but it
   is plumbing a wrapper would remove. Every layer publishes parameters, and
   every downstream layer reads them back.
5. **Backend configuration is repeated** in fifteen `backend.tf` files, differing
   by one line. Terragrunt generates it from the directory path.

## When a wrapper earns its place

Revisit this decision when any of the following becomes true:

- **More than roughly six environment-regions.** Fifteen roots is manageable;
  forty is not, and the N-way edit cost grows with the product of environments
  and layers.
- **Apply ordering causes a real incident.** The moment someone applies
  `platform` before `network` and spends an afternoon on it, the dependency
  graph has paid for itself.
- **A layer interface changes frequently.** If the roots are edited often rather
  than rarely, duplication moves from a one-off cost to a recurring one.
- **More than one AWS account.** Provider and backend configuration multiply per
  account, and generating them beats maintaining them.
- **`make drift` starts being ignored or skipped.** A guard that people route
  around is worse than no guard, and is a signal the structure is fighting them.

If those are hit, Terragrunt is the tool to adopt: it keeps the modules exactly
as they are — it wraps roots, it does not replace modules — so the migration is
confined to the `environments/` tree. `_envcommon/<layer>.hcl` declares each
layer once, per-environment `terragrunt.hcl` files supply only the differences,
and `dependency` blocks replace the SSM reads.

Doing that migration now would be premature. Doing it after the triggers above
would be overdue.

## Consequences

- Fifteen root directories, of which twelve are copies. Accepted and enforced.
- `make check` gains a `drift` stage. It is fast — three file comparisons per
  layer — and it fails loudly.
- `make validate` runs `terraform init` in seventeen roots and is slow (several
  minutes). Provider plugin caching is configured to reduce this.
- Apply order is documented in the README and in `docs/getting-started.md`
  rather than expressed in code. This is the largest honest downside.
