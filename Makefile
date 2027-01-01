convert:
	@find . -name "*.yaml" | while read -r yaml; do \
		edg="$${yaml%.yaml}.edg"; \
		[ -f "$$edg" ] && continue; \
		if ! edg validate config --config "$$yaml" > /dev/null 2>&1; then \
			echo "SKIP (invalid yaml): $$yaml"; \
			continue; \
		fi; \
		edg convert "$$yaml" -o "$$edg"; \
		if ! edg validate config --config "$$edg" > /dev/null 2>&1; then \
			echo "FAIL (invalid edg): $$edg"; \
			rm -f "$$edg"; \
		fi; \
	done

format:
	@find . -name "*.edg" -print0 | xargs -0 edg fmt -w

validate:
	@included=$$(grep -rh "^include " --include="*.edg" . 2>/dev/null | sed "s/include '//;s/'.*//"); \
	find . -name "*.edg" -not -path "*/includes/shared/*" -not -path "*/includes/output/*" -not -path "*/capture/output/*" -not -path "*/plugins/*" -not -path "*/correlated_signals/*" | sort | while read -r edg; do \
		base=$$(basename "$$edg"); \
		echo "$$included" | grep -qxF "$$base" && continue; \
		if ! edg validate config --config "$$edg" > /dev/null 2>&1; then \
			echo "FAIL: $$edg"; \
		fi; \
	done

doctor:
	@included=$$(grep -rh "^include " --include="*.edg" . 2>/dev/null | sed "s/include '//;s/'.*//"); \
	find . -name "*.edg" -not -path "*/includes/shared/*" -not -path "*/includes/output/*" -not -path "*/capture/output/*" -not -path "*/plugins/*" -not -path "*/correlated_signals/*" | sort | while read -r edg; do \
		base=$$(basename "$$edg"); \
		echo "$$included" | grep -qxF "$$base" && continue; \
		output=$$(edg doctor --config "$$edg" 2>&1); \
		if [ "$$output" != "No issues found." ]; then \
			echo "--- $$edg ---"; \
			echo "$$output"; \
		fi; \
	done

fix:
	- golangci-lint run
	- govulncheck -show verbose ./...
	- staticcheck ./...
	- go fix ./...
	- go vet ./...
	- go run golang.org/x/tools/cmd/deadcode@latest -test ./...

lint:
	golangci-lint run --fix --enable-only wsl_v5,testifylint,perfsprint,modernize --tests

lint_docs:
	vale pkg cmd docs/content README.md

teardown:
	- k3d cluster delete local
	- docker ps -aq | xargs docker rm -f
	- rm examples/jepsen/*.ndjson
	- rm -rf infra/kubernetes/crdb
