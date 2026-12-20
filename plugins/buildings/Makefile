# Buildings studio. From this directory, or from ~/Developer/buildings:
#   make && open build/Buildings.app

KIT := .
APP_ROOT ?= .
include Standalone.mk

APP := $(APP_ROOT)/build/Buildings.app
BIN := $(APP)/Contents/MacOS/Buildings
VIEW := viewer
SURFACES := textures/architecture/concrete_floor_02.jpg textures/architecture/metal_plate_02.jpg
BALCONY_DIR := $(APP)/Contents/Resources/plugins/buildings/textures/architecture
APP_OBJS := $(APP_ROOT)/build/obj/main.o $(APP_ROOT)/build/obj/AppDelegate.o \
	$(APP_ROOT)/build/obj/LCStreetRow.o $(APP_ROOT)/build/obj/LCStudioPanel.o

.PHONY: all run clean check
.DEFAULT_GOAL := all
all: $(BIN)

$(APP_ROOT)/build/obj/%.o: $(VIEW)/%.m Makefile Standalone.mk
	@mkdir -p $(@D)
	@clang $(kit_flags) -I$(VIEW) -c $< -o $@
-include $(APP_OBJS:.o=.d)

$(BIN): $(APP_OBJS) $(KIT_LIBRARY) $(VIEW)/Info.plist Makefile $(TEXTURE_DIR) $(wildcard $(TEXTURE_DIR)/*) $(SURFACES)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(VIEW)/Info.plist $(APP)/Contents/Info.plist
	swiftc $(APP_OBJS) $(KIT_LIBRARY) $(kit_frameworks) -framework UniformTypeIdentifiers -o $(BIN)
	@if test -L $(APP)/Contents/Resources/facades; then unlink $(APP)/Contents/Resources/facades; fi
	mkdir -p $(APP)/Contents/Resources/facades
	rsync -a --delete "$(TEXTURE_DIR)/" $(APP)/Contents/Resources/facades/
	mkdir -p $(BALCONY_DIR) $(APP)/Contents/Resources/plugins/buildings/textures/facades
	cp $(SURFACES) textures/architecture/catalog.json $(BALCONY_DIR)/
	rsync -a --delete "$(TEXTURE_DIR)/" $(APP)/Contents/Resources/plugins/buildings/textures/facades/
	codesign --force --deep --sign - $(APP)

run: $(BIN)
	open $(APP)

clean:
	rm -rf $(APP_ROOT)/build $(KIT_BUILD)

check: check-building-specs
