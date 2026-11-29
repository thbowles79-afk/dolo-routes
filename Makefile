# Common tasks. On a Mac you can run everything; on Linux/Windows the Python targets work.
.PHONY: test test-data test-core fixtures data project ui-test

test: test-data test-core            ## all fast tests

test-data:                           ## data pipeline tests (Python, any OS)
	python3 -m pytest -q tools/skidata/tests

test-core:                           ## routing/guidance tests (Swift; macOS or Linux with Swift 6)
	swift test --package-path Packages/SkiCore

fixtures:                            ## regenerate shared Python/Swift test fixtures
	python3 tools/skidata/fixtures.py

data:                                ## rebuild the Dolomites ski network from OpenStreetMap
	python3 tools/skidata/build_dataset.py

project:                             ## generate DoloRoutes.xcodeproj (needs XcodeGen)
	xcodegen generate

ui-test: project                     ## build + UI smoke test + screenshots (macOS)
	./scripts/ui-test.sh
