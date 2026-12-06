# Jimag-Infrastructure — credential-free verification harness.
#
# Every target here runs WITHOUT AWS credentials and costs nothing.
# `make check` is the gate: fmt -> validate -> lint -> scan -> test.
#
# Roots and modules are discovered dynamically, so this keeps working
# across the live/ -> environments/ restructure.

SHELL := /usr/bin/env bash
CURDIR_ABS := $(shell pwd)

# Seventeen roots downloading the same providers is why validate was slow.
# A shared cache makes every root after the first nearly free.
export TF_PLUGIN_CACHE_DIR := $(HOME)/.terraform.d/plugin-cache
TF_VERSION := $(shell cat .terraform-version 2>/dev/null || echo "unpinned")

# A root is any directory holding a backend.tf. Modules never declare one.
ROOTS := $(shell find . -name backend.tf -not -path '*/.terraform/*' -not -path '*/.git/*' -exec dirname {} \; 2>/dev/null | sort)
# A module is any directory under a */modules/* path that contains .tf files.
MODULES := $(shell find . -path '*modules/*' -name '*.tf' -not -path '*/.terraform/*' -not -path '*/.git/*' -exec dirname {} \; 2>/dev/null | sort -u)

.DEFAULT_GOAL := help
.PHONY: help tools check fmt fmt-fix validate lint scan test drift clean roots

help:
	@echo "Jimag-Infrastructure — Terraform $(TF_VERSION)"
	@echo ""
	@echo "  make check     Run the full gate: fmt, validate, lint, scan, test"
	@echo "  make fmt       terraform fmt -check -recursive"
	@echo "  make fmt-fix   terraform fmt -recursive (writes)"
	@echo "  make validate  terraform validate in every root"
	@echo "  make lint      tflint across the repo"
	@echo "  make scan      checkov static analysis"
	@echo "  make test      terraform test in every module with tests/"
	@echo "  make drift     Assert environment roots have not diverged"
	@echo "  make roots     List discovered roots and modules"
	@echo "  make tools     Verify required tooling is installed"
	@echo ""
	@echo "All targets run without AWS credentials."

tools:
	@fail=0; \
	for t in terraform tflint checkov; do \
	  if command -v $$t >/dev/null 2>&1; then \
	    printf "  ok      %s\n" "$$t"; \
	  else \
	    printf "  MISSING %s\n" "$$t"; fail=1; \
	  fi; \
	done; \
	have=$$(terraform version -json 2>/dev/null | grep -o '"terraform_version":"[^"]*"' | cut -d'"' -f4); \
	want=$$(cat .terraform-version 2>/dev/null); \
	if [ -n "$$want" ] && [ "$$have" != "$$want" ]; then \
	  printf "  WARN    terraform is %s but .terraform-version pins %s\n" "$$have" "$$want"; \
	fi; \
	exit $$fail

roots:
	@echo "Roots:"; for r in $(ROOTS); do echo "  $$r"; done
	@echo "Modules:"; for m in $(MODULES); do echo "  $$m"; done

check: fmt drift validate lint scan test
	@echo ""
	@echo "=========================================="
	@echo " make check PASSED"
	@echo "=========================================="

fmt:
	@echo "==> terraform fmt -check -recursive"
	@terraform fmt -check -recursive

fmt-fix:
	@terraform fmt -recursive

# init -backend=false needs no credentials; it only fetches modules/providers.
#
# .terraform/terraform.tfstate caches the backend config from the last real init.
# A cache written by an older Terraform makes init fail before it ever reaches
# validate ("unsupported attribute assume_role_duration_seconds"), so we drop it
# and keep the module/provider cache. Never touches remote state.
validate:
	@echo "==> terraform validate"
	@rc=0; \
	for r in $(ROOTS); do \
	  if ! ls $$r/*.tf >/dev/null 2>&1 || [ -z "$$(cat $$r/*.tf 2>/dev/null | tr -d '[:space:]')" ]; then \
	    printf "  skip    %s (no configuration)\n" "$$r"; continue; \
	  fi; \
	  rm -f $$r/.terraform/terraform.tfstate; \
	  if ! (cd $$r && terraform init -backend=false -input=false -no-color >/dev/null 2>&1); then \
	    printf "  INIT FAIL %s\n" "$$r"; rc=1; continue; \
	  fi; \
	  if (cd $$r && terraform validate -no-color >/dev/null 2>&1); then \
	    printf "  ok      %s\n" "$$r"; \
	  else \
	    printf "  FAIL    %s\n" "$$r"; (cd $$r && terraform validate -no-color 2>&1 | sed 's/^/            /'); rc=1; \
	  fi; \
	done; \
	exit $$rc

lint:
	@echo "==> tflint"
	@tflint --init --config=$(CURDIR_ABS)/.tflint.hcl >/dev/null 2>&1 || true
	@TFLINT_CONFIG_FILE=$(CURDIR_ABS)/.tflint.hcl tflint --recursive --no-color

scan:
	@echo "==> checkov"
	@# Pinned to the CI version. Falls back to Docker, and fails if neither works:
	@# piping to tail once hid "checkov: command not found" behind a PASSED.
	@set -o pipefail; \
	if command -v checkov >/dev/null 2>&1; then CK="checkov"; \
	else CK="docker run --rm -v $(CURDIR):/tf -w /tf bridgecrew/checkov:3.3.11"; fi; \
	$$CK -d . --framework terraform --quiet --compact --skip-path '.terraform' --skip-path '.git' 2>&1 | tail -60

test:
	@echo "==> terraform test"
	@found=0; rc=0; \
	for m in $(MODULES) $(ROOTS); do \
	  if ls $$m/tests/*.tftest.hcl >/dev/null 2>&1; then \
	    found=1; \
	    (cd $$m && terraform init -backend=false -input=false -no-color >/dev/null 2>&1); \
	    if (cd $$m && terraform test -no-color); then \
	      printf "  ok      %s\n" "$$m"; \
	    else \
	      printf "  FAIL    %s\n" "$$m"; rc=1; \
	    fi; \
	  fi; \
	done; \
	if [ $$found -eq 0 ]; then echo "  WARN    no .tftest.hcl files found yet"; fi; \
	exit $$rc

# Environment roots are intentionally identical per layer -- only backend.tf and
# terraform.tfvars differ. See docs/adr/0004-plain-terraform-layered-roots.md.
#
# This turns that duplication from a silent risk into an enforced invariant: edit
# dev's network root without editing prod's and this fails.
drift:
	@echo "==> environment root drift"
	@rc=0; \
	envs=$$(find environments -mindepth 2 -maxdepth 2 -type d -not -path '*global*' | sort); \
	first=$$(echo "$$envs" | head -1); \
	layers=$$(ls "$$first" 2>/dev/null); \
	for layer in $$layers; do \
	  layer_ok=1; \
	  for f in main.tf variables.tf outputs.tf versions.tf providers.tf; do \
	    ref="$$first/$$layer/$$f"; \
	    [ -f "$$ref" ] || continue; \
	    for env in $$envs; do \
	      cmp -s "$$ref" "$$env/$$layer/$$f" || { \
	        printf "  DRIFT   %s\n          differs from %s\n" "$$env/$$layer/$$f" "$$ref"; \
	        layer_ok=0; rc=1; }; \
	    done; \
	  done; \
	  [ $$layer_ok -eq 1 ] && printf "  ok      %s (identical across %s environments)\n" "$$layer" "$$(echo "$$envs" | wc -l | tr -d ' ')"; \
	done; \
	exit $$rc

clean:
	@find . -type d -name '.terraform' -not -path '*/.git/*' -prune -exec rm -rf {} + 2>/dev/null || true
	@echo "removed .terraform directories"
