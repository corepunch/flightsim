# Stamp only the private device build. The app ID and bundle path stay unchanged.
.PHONY: cold-return-device
ios-device: cold-return-device
cold-return-device:
	@./build.sh ios-device
	@plutil -replace UIDeviceFamily -json '[1]' build/iOS/iphoneos-arm64/$(GAME_ID).app/Info.plist
	@plutil -insert ColdReturnDevelopment -bool true build/iOS/iphoneos-arm64/$(GAME_ID).app/Info.plist

iphone:
	@python3 -B games/$(GAME)/tools/install_cold_return.py --build
