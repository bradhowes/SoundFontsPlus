PLATFORM_IOS = iOS Simulator,name=iPad mini (A20 Pro)
IOS_SIM = 4DF1AA75-A2F8-4E1A-AF15-154F8671CBBC
PLATFORM_MACOS = macOS
SCHEME = SoundFontsPlus
WORKSPACE = $(PWD)/.workspace
BUILD_FLAGS = -skipMacroValidation \
              -skipPackagePluginValidation \
              -enableCodeCoverage YES \
	      -collect-test-diagnostics never \
	      -workspace SoundFontsPlus.xcworkspace \
              -scheme $(SCHEME) \
	      -clonedSourcePackagesDirPath "$(WORKSPACE)"

ifeq ($(GITHUB_ENV),)
XCB = | xcbeautify --renderer github-actions
endif

default: report

# Cannot run tests on macOS target
report: coverage-iOS # percentage-macOS
	@if [[ -n "$$GITHUB_ENV" ]]; then \
	  echo "PERCENTAGE=$$(< coverage/iOS/percentage.txt)" >> $$GITHUB_ENV; \
	fi

coverage-iOS: test-iOS
	rm -rf coverage/iOS
	-mkdir -p coverage/iOS
	cp -r $(PWD)/.DerivedData-iOS/Logs/Test/*.xcresult coverage/iOS
	bash $(PWD)/scripts/coverage_reporter.sh iOS > coverage/iOS/percentage.txt
	echo "iOS Coverage Pct:"
	cat coverage/iOS/percentage.txt

coverage-macOS: test-macOS
	rm -rf coverage/macOS
	-mkdir -p coverage/macOS
	cp -r $(PWD)/.DerivedData-macOS/Logs/Test/*.xcresult coverage/macOS
	bash $(PWD)/scripts/coverage_reporter.sh macOS > coverage/macOS/percentage.txt
	echo "macOS Coverage Pct:"
	cat coverage/macOS/percentage.txt

test-iOS: clean
	rm -rf "$(PWD)/.DerivedData-iOS"
	make -v
	set -o pipefail && xcodebuild test \
		$(BUILD_FLAGS) \
		-derivedDataPath "$(PWD)/.DerivedData-iOS" \
		-destination platform="$(PLATFORM_IOS)" \
		$(XCB)

test-macOS:
	rm -rf "$(PWD)/.DerivedData-macOS"
	set -o pipefail && xcodebuild test \
		$(BUILD_FLAGS) \
		-derivedDataPath "$(PWD)/.DerivedData-macOS" \
		-destination platform="$(PLATFORM_MACOS)" \
		$(XCB)

run:
	set -o pipefail && xcodebuild build \
		-skipMacroValidation -skipPackagePluginValidation -scheme $(SCHEME) \
		-derivedDataPath "$(PWD)/.DerivedData-iOS" \
		-destination platform="$(PLATFORM_IOS)" \
		$(XCB)
	xcrun simctl install $(IOS_SIM) ./.DerivedData-iOS/Build/Products/Debug-iphonesimulator/SoundFontsPlus.app
	xcrun simctl launch $(IOS_SIM) com.braysoftware.SoundFontsPlus

clean:
	-rm -rf "$(PWD)/.DerivedData-iOS" "$(PWD)/.DerivedData-macOS" "$(WORKSPACE)" coverage_iOS coverage_macOS

.PHONY: report test-iOS test-macOS coverage-iOS coverage-macOS coverage-iOS percentage-macOS percentage-iOS
