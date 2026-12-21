APP := build/BatteryLid.app
CONTENTS := $(APP)/Contents
BIN := $(CONTENTS)/MacOS/BatteryLid
FRAMEWORKS := -framework Cocoa -framework IOKit -framework CoreGraphics

.PHONY: all build test check install uninstall clean

all: build

build: clean
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	/usr/bin/xcrun clang -mmacosx-version-min=14.0 -fobjc-arc -O2 -Wall \
		Sources/BatteryLid.m Sources/MenuHeader.m Sources/PowerInput.m $(FRAMEWORKS) -o "$(BIN)"
	cp Resources/Info.plist "$(CONTENTS)/Info.plist"
	@for locale in Resources/*.lproj; do \
		if [ -d "$$locale" ]; then cp -R "$$locale" "$(CONTENTS)/Resources/" || exit 1; fi; \
	done
	/usr/bin/codesign --force --sign - "$(APP)"
	/usr/bin/codesign --verify --strict "$(APP)"

test: build
	/usr/bin/plutil -lint "$(CONTENTS)/Info.plist" scripts/launch-agent.plist
	@for strings in "$(CONTENTS)"/Resources/*.lproj/*.strings; do \
		if [ -f "$$strings" ]; then /usr/bin/plutil -lint "$$strings" || exit 1; fi; \
	done
	/bin/zsh -n scripts/manage.sh
	/bin/zsh scripts/manage.sh --test-agent
	"$(BIN)" --self-test
	/usr/bin/xcrun clang -mmacosx-version-min=14.0 -fobjc-arc -Wall -ISources \
		Sources/PowerInput.m Tests/PowerInputTests.m -framework IOKit -framework Foundation -o build/PowerInputTests
	./build/PowerInputTests

check: build
	"$(BIN)" --check

install: test
	/bin/zsh scripts/manage.sh install

uninstall:
	/bin/zsh scripts/manage.sh uninstall

clean:
	@test ! -L build || { echo 'Refusing to clean a symlinked build directory.' >&2; exit 1; }
	rm -rf "$(APP)"
	rm -f build/PowerInputTests
