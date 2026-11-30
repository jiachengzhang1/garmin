# Garmin projects: shared commands. Run `make help`.
.PHONY: help check devkey hooks

help:
	@echo "make check    run every test/lint/security check (same as GitHub Actions)"
	@echo "make hooks    install the pre-commit checks (once per clone)"
	@echo "make devkey   create the Connect IQ signing key (once per computer)"
	@echo "Per project:  make -C tesla-remote help"

check:
	scripts/check.sh

hooks:
	pre-commit install

# Creates the Connect IQ developer key shared by all Garmin projects here.
devkey:
	@test ! -f .developer_key || (echo ".developer_key already exists; not overwriting" && exit 1)
	@umask 077 && openssl genrsa -out .developer_key.pem 4096 2>/dev/null
	@umask 077 && openssl pkcs8 -topk8 -inform PEM -outform DER -in .developer_key.pem -out .developer_key -nocrypt
	@rm -f .developer_key.pem
	@echo "Created .developer_key. Back it up in your password manager (you need it to update your apps)."
