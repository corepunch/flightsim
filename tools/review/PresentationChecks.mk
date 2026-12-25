.PHONY: check-presentation
check-presentation: build/tools/PresentationReview
	@$<

build/tools/PresentationReview: tools/review/PresentationReview.m sources/render/presentation/Presentation.h tools/review/PresentationChecks.mk
	@mkdir -p $(@D)
	@clang -fobjc-arc -O2 -Wall -Wextra -Werror $< -framework Foundation -framework SceneKit -o $@
