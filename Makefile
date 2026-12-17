SHELL := /bin/zsh

.PHONY: build install rollback clean

build:
	./scripts/build-app.sh

install:
	./scripts/install.sh

rollback:
	./scripts/rollback.sh

clean:
	rm -rf build
