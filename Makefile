.PHONY: app run install icon uninstall clean

app:
	./scripts/build-app.sh

run: app
	open build/tvBar.app

install: app
	./scripts/install-app.sh

icon:
	./scripts/make-icon.sh

uninstall:
	pkill -x tvBar || true
	rm -rf /Applications/tvBar.app

clean:
	rm -rf .build build
