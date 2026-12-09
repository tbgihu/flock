.PHONY: help install update build test identity uninstall clean dmg

## make            list these targets: nothing runs until you name one
help:
	@sed -n 's/^## //p' Makefile

## make install    create the signing identity, build, and install to /Applications/Flock.app (SWITCH=1 to
##                 replace a release installed from the disk image)
install:
	@scripts/install.sh --check
	@scripts/identity.sh
	@scripts/build.sh
	@scripts/install.sh

## make update     build the newest commit of the upstream (fast-forward only) and install it now
update:
	@scripts/update.sh

## make build      build build/Flock.app only (DEBUG=1 for a debug build)
build:
	@scripts/build.sh

## make dmg        build a release into build/release: the disk image, SHA256SUMS and its signature
dmg:
	@scripts/dmg.sh

## make test       run the unit tests
test:
	@scripts/test.sh

## make identity   create the local signing certificate
identity:
	@scripts/identity.sh

## make uninstall  remove Flock, everything it stored and then this clone, after asking
uninstall:
	@scripts/uninstall.sh

## make clean      remove build products
clean:
	@rm -rf build .build
