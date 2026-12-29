# The native art and animation inputs are owner-local. Rebuild a missing set
# before packaging or running a character review from a fresh checkout.
BASEMESH_ROOT ?= $(HOME)/Desktop/basemesh
harbor_characters := games/harbor-district/tools/characters
.PHONY: characters harbor-character-assets
characters:
	@python3 -B $(harbor_characters)/catalog.py --build "$(BASEMESH_ROOT)"

harbor-character-assets:
	@python3 -B $(harbor_characters)/catalog.py --ensure "$(BASEMESH_ROOT)"
