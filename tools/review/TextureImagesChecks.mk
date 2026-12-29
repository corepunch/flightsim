.PHONY: check-texture-images
check-texture-images: build/tools/TextureImagesReview
	@$<

build/tools/TextureImagesReview: tools/review/TextureImagesReview.m sources/render/TextureImages.m sources/render/TextureImages.h tools/review/TextureImagesChecks.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -O2 -Wall -Wextra -Werror tools/review/TextureImagesReview.m sources/render/TextureImages.m -framework Foundation -framework CoreGraphics -framework ImageIO -framework SceneKit -framework AppKit -framework Metal -o $@
