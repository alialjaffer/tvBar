.PHONY: app run install check test release icon uninstall clean

app:
	./scripts/build-app.sh

run: app
	open build/tvBar.app

install: app
	./scripts/install-app.sh

check:
	./scripts/install-app.sh --check

test:
	./scripts/swiftpm.sh test

release:
	./scripts/build-app.sh --archive

icon:
	./scripts/make-icon.sh

uninstall:
	pkill -x tvBar || true
	rm -rf /Applications/tvBar.app

clean:
	rm -rf .build build
