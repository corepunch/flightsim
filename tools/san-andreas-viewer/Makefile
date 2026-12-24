ROOT := ../..
APP := $(ROOT)/build/SanAndreasViewer.app
SOURCES := main.m SAWorld.m SAViewer.m SAInspector.m
FLAGS := -fobjc-arc -O2 -Wall -Wextra -framework Cocoa -framework SceneKit -framework UniformTypeIdentifiers

.PHONY: all check
all: $(APP)/Contents/MacOS/SanAndreasViewer

check: $(ROOT)/build/tools/SAWorldTests
	@"$<"

$(ROOT)/build/tools/SAWorldTests: SAWorldTests.m SAWorld.m Viewer.h Makefile
	@mkdir -p "$(@D)"
	xcrun clang $(FLAGS) SAWorldTests.m SAWorld.m -o "$@"

$(APP)/Contents/MacOS/SanAndreasViewer: $(SOURCES) Viewer.h Info.plist Makefile
	@mkdir -p "$(APP)/Contents/MacOS"
	xcrun clang $(FLAGS) $(SOURCES) -o "$@"
	cp Info.plist "$(APP)/Contents/Info.plist"
