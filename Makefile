WORKFLOWS_DIR ?= $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
STATE_DIR ?= state
REGISTRY_DIR ?= .
LISTS_DIR ?= $(REGISTRY_DIR)/trust-lists
TOOL_VERSION ?= v0.4.2
TOOL_SHA256_AMD64 ?= 750a5473f5570cfa252aed2936b5c6eb59f16c9ac70fb6142327b7b6eada81ed
TOOL_SHA256_ARM64 ?= 63e6cba4133a6c38bc7a16ed342a98c33a26392b3e080b65bd712ad3de3901c5
TSL_TOOL_VERSION ?= v0.8.6
TSL_TOOL_SHA256_AMD64 ?= e6920fa4e036c7acdfe237464f7a6fd5d9b297c369c16697b7b83f2d9ce986d9
DEST_DIR ?= $(HOME)/.local/bin

export WORKFLOWS_DIR STATE_DIR REGISTRY_DIR LISTS_DIR TOOL_VERSION

.PHONY: help install-tools install-ca-tool install-tsl-tool plan check-trust-lists bootstrap apply apply-plan publish publish-heartbeat revoke trust-lists render-plan-comment render-applied-comment render-revoke-issue lint test

help:
	@printf '%s\n' \
	  'Paths: WORKFLOWS_DIR, STATE_DIR, REGISTRY_DIR, LISTS_DIR' \
	  'install-tools       Install both pinned tools (DEST_DIR, TOOL_VERSION, TOOL_SHA256_AMD64, TOOL_SHA256_ARM64, TSL_TOOL_VERSION, TSL_TOOL_SHA256_AMD64)' \
	  'install-ca-tool     Install the pinned siros-wrpac-tool' \
	  'install-tsl-tool    Install the pinned tsl-tool' \
	  'plan                Dry-run without a key (STATE_DIR, REGISTRY_DIR, CHANGED_FILES)' \
	  'check-trust-lists   Validate anchors (LISTS_DIR, STATE_DIR)' \
	  'bootstrap           Initialize state (BASE_URL, CA_NAME, REGISTRAR_NAME, ORGANIZATION, PKCS11_MODULE, PKCS11_TOKEN, SIROS_WRPAC_PKCS11_PIN)' \
	  'apply               Reconcile state (STATE_DIR, REGISTRY_DIR, BEFORE_SHA, HEAD_SHA, SIROS_WRPAC_PKCS11_PIN)' \
	  'apply-plan          Dry-run and guard a push (STATE_DIR, REGISTRY_DIR, BEFORE_SHA, HEAD_SHA)' \
	  'publish             Publish state (STATE_DIR, SIROS_WRPAC_PKCS11_PIN)' \
	  'publish-heartbeat   Ping the optional monitor (HEARTBEAT_URL)' \
	  'revoke              Revoke a client (CLIENT, REASON, STATE_DIR, SIROS_WRPAC_PKCS11_PIN)' \
	  'trust-lists         Sign lists (LISTS_DIR, STATE_DIR, PKCS11_MODULE, TOKEN_LABEL, KEY_LABEL, KEY_ID, SIROS_WRPAC_PKCS11_PIN)' \
	  'render-plan-comment    Build a plan report (PLAN_FILE, COMMENT_FILE, TOOL_VERSION, STATE_REPO)' \
	  'render-applied-comment Build an apply report (PLAN_FILE, COMMENT_FILE, STATE_DIR, STATE_REPO, STATE_COMMIT_SHA)' \
	  'render-revoke-issue    Build a revocation report (CLIENT_ID, CLIENT_SERIAL, REVOKE_REASON, GITHUB_ACTOR, STATE_REPO, STATE_COMMIT_SHA, ISSUE_BODY_FILE)' \
	  'lint                ShellCheck scripts' \
	  'test                Run the local SoftHSM integration test'

install-tools: install-ca-tool install-tsl-tool

install-ca-tool:
	@"$(WORKFLOWS_DIR)/scripts/install-tool.sh" "$(TOOL_VERSION)" "$(TOOL_SHA256_AMD64)" "$(TOOL_SHA256_ARM64)" "$(DEST_DIR)"

install-tsl-tool:
	@"$(WORKFLOWS_DIR)/scripts/install-tsl-tool.sh" "$(TSL_TOOL_VERSION)" "$(TSL_TOOL_SHA256_AMD64)" "$(DEST_DIR)"

plan:
	@"$(WORKFLOWS_DIR)/scripts/plan.sh"

check-trust-lists:
	@"$(WORKFLOWS_DIR)/scripts/check-trust-list-anchors.sh" "$(LISTS_DIR)" "$(STATE_DIR)/deployment"

bootstrap:
	@"$(WORKFLOWS_DIR)/scripts/bootstrap.sh"

apply:
	@"$(WORKFLOWS_DIR)/scripts/apply.sh"

apply-plan:
	@"$(WORKFLOWS_DIR)/scripts/apply-plan.sh"

publish:
	@"$(WORKFLOWS_DIR)/scripts/publish.sh"

publish-heartbeat:
	@"$(WORKFLOWS_DIR)/scripts/publish-heartbeat.sh"

revoke:
	@"$(WORKFLOWS_DIR)/scripts/revoke.sh"

trust-lists:
	@"$(WORKFLOWS_DIR)/scripts/trust-lists.sh"

render-plan-comment:
	@"$(WORKFLOWS_DIR)/scripts/render-plan-comment.sh"

render-applied-comment:
	@"$(WORKFLOWS_DIR)/scripts/render-applied-comment.sh"

render-revoke-issue:
	@"$(WORKFLOWS_DIR)/scripts/render-revoke-issue.sh"

lint:
	@find "$(WORKFLOWS_DIR)/scripts" -type f -name '*.sh' -exec shellcheck -x -P "$(WORKFLOWS_DIR)" {} +

test:
	@"$(WORKFLOWS_DIR)/scripts/test-local.sh"
