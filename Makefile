ALL_GO_MOD_DIRS := $(shell find . -type f -name 'go.mod' -exec dirname {} \; | sort)
MODULE_TYPE ?= providers
FLAGD_TESTBED = flagd-testbed
FLAGD_SYNC = sync-testbed
GOLANGCI_LINT_VERSION := v2.13.2
GOBIN := $(or $(shell go env GOBIN),$(shell go env GOPATH | cut -d: -f1)/bin)

# MODULE=providers/flagd limits e2e and lint to that folder and the modules below it, as CI does.
MODULE ?=
MODULE_GO_MOD_DIRS := $(if $(MODULE),$(filter ./$(MODULE) ./$(MODULE)/%,$(ALL_GO_MOD_DIRS)),$(ALL_GO_MOD_DIRS))
# a typo must not pass by running nothing
ifeq ($(strip $(MODULE_GO_MOD_DIRS)),)
$(error no go.mod in or below MODULE=$(MODULE))
endif

# from #940, limited to MODULE like e2e and lint; for the proof runs only
TCK_GO_MOD_DIRS := $(filter-out ./tools/%,$(filter %/tck,$(MODULE_GO_MOD_DIRS)))
TCK_TIMEOUT ?= 20m

workspace-init:
	go work init
	$(foreach module, $(ALL_GO_MOD_DIRS), go work use $(module) &&) true

workspace-update:
	$(foreach module, $(ALL_GO_MOD_DIRS), go work use $(module) &&) true

test:
	go list -f '{{.Dir}}/...' -m | xargs -I{} go test -v {}

# call with TESTCONTAINERS_RYUK_DISABLED="true" to avoid problems with podman on Macs
e2e:
	go clean -testcache && $(if $(MODULE),printf '%s/...\n' $(MODULE_GO_MOD_DIRS),go list -f '{{.Dir}}/...' -m) | xargs -I{} go test -timeout=15m -tags=e2e {}

# -v, because go test over a package list discards all output of a passing package. Lines are cut at
# 2000 bytes: a single provider warning can run to megabytes and repeat for every flag sync. The
# suites' result lines are printed again at the end, and added to the job summary in CI.
#
# The exit status never depends on that text: a module passed only if the marker written after its
# go test succeeded exists.
tck:
	@tmp=$$(mktemp -d) || exit 1; status=0; n=0; \
	for dir in $(TCK_GO_MOD_DIRS); do \
		n=$$((n + 1)); \
		{ go test -v -count=1 -timeout=$(TCK_TIMEOUT) -tags=tck $$dir/... 2>&1 && : > "$$tmp/$$n.passed"; } \
			| cut -b1-2000 | tee -a "$$tmp/log"; \
		[ -f "$$tmp/$$n.passed" ] || { status=1; printf '\nmake tck: %s failed\n' "$$dir" | tee -a "$$tmp/log"; }; \
	done; \
	results=$$(grep -aE '^(tck \[|tck: |make tck: )' "$$tmp/log" 2>/dev/null); rm -rf "$$tmp"; \
	printf '\n== Provider TCK results ==\n%s\n' "$$results"; \
	if [ -n "$$GITHUB_STEP_SUMMARY" ]; then printf '### Provider TCK\n\n```\n%s\n```\n' "$$results" >> "$$GITHUB_STEP_SUMMARY"; fi; \
	exit $$status

# installs only if the pinned version is not there: building it takes minutes
golangci-lint:
	@${GOBIN}/golangci-lint version --short 2>/dev/null | grep -qxF '$(GOLANGCI_LINT_VERSION:v%=%)' \
		|| go install -v github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION)

# every module is linted, and any one that fails fails the target. Submodules are not ours to lint.
SUBMODULE_DIRS = $(addprefix ./,$(shell git config -f .gitmodules --get-regexp '\.path$$' | cut -d' ' -f2))
lint: golangci-lint
	@status=0; for dir in $(filter-out $(addsuffix /%,$(SUBMODULE_DIRS)),$(MODULE_GO_MOD_DIRS)); do \
		echo "golangci-lint run $$dir/..."; \
		${GOBIN}/golangci-lint run $$dir/... || status=1; \
	done; exit $$status

vulncheck:
	go install golang.org/x/vuln/cmd/govulncheck@latest
	$(foreach module, $(ALL_GO_MOD_DIRS), cd $(module) && ${GOBIN}/govulncheck ./... && cd - > /dev/null;)

new-provider:
	mkdir ./providers/$(MODULE_NAME)
	cd ./providers/$(MODULE_NAME) && go mod init github.com/open-feature/go-sdk-contrib/providers/$(MODULE_NAME) && touch README.md
	$(MAKE) append-to-release-please MODULE_TYPE=providers MODULE_NAME=$(MODULE_NAME)

new-hook:
	mkdir ./hooks/$(MODULE_NAME)
	cd ./hooks/$(MODULE_NAME) && go mod init github.com/open-feature/go-sdk-contrib/hooks/$(MODULE_NAME) && touch README.md
	$(MAKE) append-to-release-please MODULE_TYPE=hooks MODULE_NAME=$(MODULE_NAME)

append-to-release-please:
	jq '.packages += {"${MODULE_TYPE}/${MODULE_NAME}": {"release-type":"go","package-name":"${MODULE_TYPE}/${MODULE_NAME}","bump-minor-pre-major":true,"bump-patch-for-minor-pre-major":true,"versioning":"default","extra-files": []}}' release-please-config.json > tmp.json
	mv tmp.json release-please-config.json
