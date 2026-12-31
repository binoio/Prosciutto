# Runs the platform-independent ProsciuttoCore test suite on Linux.
# The SwiftUI app target is excluded automatically by Package.swift when the
# host is not macOS.
#
#   docker build -t prosciutto-core-tests -f ProsciuttoApp/Dockerfile ProsciuttoApp
#   docker run --rm prosciutto-core-tests
FROM swift:6.0-noble

WORKDIR /workspace
COPY Package.swift ./
COPY Sources/ProsciuttoCore ./Sources/ProsciuttoCore
COPY Tests/ProsciuttoCoreTests ./Tests/ProsciuttoCoreTests

RUN swift build --build-tests

CMD ["swift", "test", "--skip-build"]
