ROOT := ../..
APP := $(ROOT)/build/SanAndreasViewer.app
SOURCE := Viewer.swift

.PHONY: all
all: $(APP)/Contents/MacOS/SanAndreasViewer

$(APP)/Contents/MacOS/SanAndreasViewer: $(SOURCE) Info.plist
	@mkdir -p "$(APP)/Contents/MacOS" "$(ROOT)/build/SanAndreasViewerModuleCache"
	xcrun swiftc -O -module-cache-path "$(ROOT)/build/SanAndreasViewerModuleCache" "$(SOURCE)" -o "$@" -framework Cocoa -framework SceneKit
	cp Info.plist "$(APP)/Contents/Info.plist"
