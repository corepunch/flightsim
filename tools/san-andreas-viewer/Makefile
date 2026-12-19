ROOT := ../..
APP := $(ROOT)/build/SanAndreasViewer.app
SOURCES := main.swift Viewer.swift Inspector.swift

.PHONY: all
all: $(APP)/Contents/MacOS/SanAndreasViewer

$(APP)/Contents/MacOS/SanAndreasViewer: $(SOURCES) Info.plist Makefile
	@mkdir -p "$(APP)/Contents/MacOS" "$(ROOT)/build/SanAndreasViewerModuleCache"
	xcrun swiftc -O -module-cache-path "$(ROOT)/build/SanAndreasViewerModuleCache" $(SOURCES) -o "$@" -framework Cocoa -framework SceneKit
	cp Info.plist "$(APP)/Contents/Info.plist"
