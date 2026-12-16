EMACS ?= emacs
PY    ?= python3

.PHONY: build serve new clean check

build: clean
	$(EMACS) --batch -Q -l build/publish.el -f my/build-site
	$(PY) build/make_index.py
	touch public/.nojekyll

serve:
	$(PY) -m http.server -d public 8000

# make new SECTION=meetings TITLE="Weekly sync"
new:
	@test -n "$(SECTION)" -a -n "$(TITLE)" || { echo 'usage: make new SECTION=projects|progress|meetings TITLE="..."'; exit 1; }
	@tpl=templates/$$(echo "$(SECTION)" | sed 's/^projects$$/project/;s/^meetings$$/meeting/').org; \
	 test -f "$$tpl" || { echo "unknown SECTION '$(SECTION)'"; exit 1; }; \
	 slug=$$(echo "$(TITLE)" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]\{1,\}/-/g;s/^-//;s/-$$//'); \
	 day=$$(date +%Y-%m-%d); \
	 if [ "$(SECTION)" = projects ]; then f=org/projects/$$slug.org; else f=org/$(SECTION)/$$day-$$slug.org; fi; \
	 test ! -e "$$f" || { echo "$$f exists"; exit 1; }; \
	 sed -e "s/@TITLE@/$(TITLE)/g" -e "s/@DATE@/[$$(date '+%Y-%m-%d %a')]/g" "$$tpl" > "$$f"; \
	 echo "created $$f"

clean:
	rm -rf public .build .org-timestamps

check:
	$(PY) build/check.py public
