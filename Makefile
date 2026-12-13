.PHONY: all clean docs-gen \
		changelogs-gen \
		readme-version-table-update \
		lint lint-all sec-scan vuln-scan-all tidy-all upgrade release test-all coverage test leak \
		bench bench-compare

help: ## show this help
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z0-9_-]+:.*?## / {sub("\\\\n",sprintf("\n%22c"," "), $$2);printf "\033[36m%-25s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

all: docs-gen changelogs-gen readme-version-table-update

# ALL_MODULES=$(shell go work edit -json | grep DiskPath | sed -E 's:^.*gocom/(.*)":\1:' | sed -E 's:/v[0-9]+$$::')

ALL_MODULES=$(shell go work edit -json | sed -n 's|.*"DiskPath": "\./\(.*\)".*|\1|p')

ALL_MODULES_SPACE_SEP=$(shell echo $(ALL_MODULES) | xargs printf "%s ")

ALL_MODULES_DOTDOTDOT=$(shell echo $(ALL_MODULES) | xargs printf "./%s/... ")

SHELL = /bin/bash

########
# docs #
########

test-echo:
	echo $(ALL_MODULES_SPACE_SEP)

docs-gen: ## generate docs for every module, as markdown thanks to https://github.com/princjef/gomarkdoc
	@( \
		for module in $(ALL_MODULES_SPACE_SEP); do \
			gomarkdoc --output ./$$module/README.md ./$$module/ && \
			printf "docs generated for $$module!\n"; \
			git commit -m "docs: update docs for module $$module" ./$$module/README.md; \
		done \
	)


##############
# changelogs #
##############

changelogs-gen: ## generate changelog for every module.
	@for module in $(ALL_MODULES_SPACE_SEP); do \
		git cliff \
			--tag-pattern "$$module/v[0-9]*" \
			--include-path "**/$$module/*" \
			-o ./$$module/CHANGELOG.md && \
		printf "\nchangelog generated for $$module!\n"; \
		git commit -m "docs(changelog): update CHANGELOG.md for $$(git describe --abbrev=0 --tags $$(git rev-list --tags="$$module/v[0-9].*" --max-count=1))" ./$$module/CHANGELOG.md; \
	done



#############################
# versions update in README #
#############################

readme-version-table-update: ## set each go.work module's version in the README table to its latest release tag
	@for module in $(ALL_MODULES); do \
		latest=$$(git tag --list "$$module/v*" --sort=-version:refname | grep -E "/v[0-9]+\.[0-9]+\.[0-9]+$$" | head -n1 | sed "s|^$$module/v||"); \
		if [ -z "$$latest" ]; then echo "$$module: no release tag, skipped"; continue; fi; \
		grep -qF "| [$$module]($$module)" README.md || { echo "$$module: no row in README.md, skipped"; continue; }; \
		awk -F'|' -v OFS='|' -v row="| [$$module]($$module)" -v v="$$latest" \
			'index($$0, row) == 1 { sub(/[^ ]+/, v, $$4) } 1' README.md > README.md.tmp && mv README.md.tmp README.md; \
		echo "$$module: $$latest"; \
	done


########
# lint #
########

lint-all: ## lints the entire codebase, fails if any module has issues
	@( \
		status=0; \
		for module in $(ALL_MODULES_SPACE_SEP); do \
			echo "checking" $$module; \
			(cd $$module && golangci-lint run) || status=1; \
		done; \
		exit $$status \
	)

lint-specific: ## lints a specific module
	@( \
		select module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			pushd $$module > /dev/null; \
			golangci-lint run ; \
			popd > /dev/null; \
			break; \
		done \
	)

#######
# sec #
#######

sec-scan: trivy-scan vuln-scan-all ## scan for sec issues

trivy-scan: ## scan for sec issues with trivy (trivy binary needed)
	trivy fs --exit-code 1 --no-progress --severity HIGH ./

vuln-scan-all: ## scan for sec issues with govulncheck (govulncheck binary needed), fails if any module is affected
	@( \
		status=0; \
		for module in $(ALL_MODULES_SPACE_SEP); do \
			echo "scanning" $$module; \
			(cd $$module && govulncheck ./...) || status=1; \
		done; \
		exit $$status \
	)

###########
# tidy    #
###########

tidy-all: ## go mod tidy every module, fails if any module cannot be tidied
	@( \
		status=0; \
		for module in $(ALL_MODULES_SPACE_SEP); do \
			(cd $$module && go mod tidy) || status=1; \
		done; \
		exit $$status \
	)

###########
# upgrade #
###########

upgrade: ## upgrade selection module dependencies (beware, it can break everything)
	@( \
		select module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			pushd $$module > /dev/null; \
			go mod tidy && \
			go get -t -u ./... && \
			go mod tidy ; \
			popd > /dev/null; \
			break; \
		done \
	)

########
# deps #
########

download-all: ## download all dependencies for the different modules
	@( \
		for module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			pushd $$module > /dev/null; \
			go mod download ; \
			popd > /dev/null; \
		done \
	)

###########
# release #
###########

release: release-specific readme-version-table-update ## release selection module, gen-changelog, gen docs, commit and tag and update the version table

release-specific: ## release selection module, gen-changelog, gen docs, commit and tag
	@select module in $(ALL_MODULES_SPACE_SEP); do \
		[ -z "$$module" ] && break; \
		printf "latest tag for $$module: "; \
		git tag --list --sort=version:refname "$$module/v*" | tail -1; \
		printf "new tag (form $$module/vX.Y.Z): "; \
		read -r TAG; \
		git cliff --tag $$TAG --tag-pattern "$$module/v[0-9]*" --include-path "**/$$module/*" -o ./$$module/CHANGELOG.md && \
		{ git diff --quiet -- ./$$module/CHANGELOG.md || git commit -m "docs(changelog): update CHANGELOG.md for $$TAG" ./$$module/CHANGELOG.md; } && \
		gomarkdoc --output ./$$module/README.md ./$$module/ && \
		{ git diff --quiet -- ./$$module/README.md || git commit -m "docs: update docs for module $$module" ./$$module/README.md; } && \
		go work sync && \
		{ git diff --quiet -- ./go.work ./go.work.sum || git commit -m "chore: update go.work" ./go.work ./go.work.sum; } && \
		git tag -m "$$TAG" $$TAG && \
		printf "\nrelease tagged $$TAG\nif everything looks good, run: git push origin $$TAG\n"; \
		break; \
	done


#########
# tests #
#########

test-all:
	@go test -race -failfast $(ALL_MODULES_DOTDOTDOT)

coverage:
	go test $(ALL_MODULES_DOTDOTDOT) -race -failfast -covermode=atomic -coverprofile=./coverage.out

test: ## launch tests for a selection module
	@( \
		select module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			go test ./$$module/... -cover -race -covermode=atomic -failfast -coverprofile=./$$module/coverage.out; \
			break; \
		done \
	)

bench: ## launch bench for a selection module
	@( \
		select module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			go test ./$$module/... -bench=. -benchmem | tee ./$$module/bench.txt; \
			break; \
		done \
	)

bench-compare: ## compare benchs results for selection module
	@( \
		select module in $(ALL_MODULES_SPACE_SEP); do \
			if [ -z $$module ]; then \
				break; \
			fi; \
			benchstat ./$$module/bench.txt; \
			break; \
		done \
	)

###########
#   GCI   #
###########

gci-format: ## format repo through gci linter
	gci write ./ --skip-generated -s standard -s default -s "Prefix(github.com/induzo)"
