# qcc-panel — Makefile

VERSION ?= 0.4.1
BIN := qcc-panel
LDFLAGS := -s -w -X main.Version=$(VERSION)
GOFLAGS := -trimpath
PREFIX ?= /usr/local

.PHONY: all build run clean install test vet fmt release

all: build

build:
	go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o $(BIN) ./cmd/qcc-panel

run: build
	./$(BIN) panel --config ./examples/panel.json

vet:
	go vet ./...

fmt:
	gofmt -s -w .

test:
	go test ./...

clean:
	rm -f $(BIN) qcc-panel-*.tar.gz qcc-panel-*.zip
	rm -rf dist/

install: build
	install -m 0755 $(BIN) $(PREFIX)/bin/$(BIN)

uninstall:
	rm -f $(PREFIX)/bin/$(BIN)

# Cross-compile a release archive for linux/{amd64,arm64}
release: clean
	mkdir -p dist
	GOOS=linux GOARCH=amd64 go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o dist/$(BIN)-linux-amd64 ./cmd/qcc-panel
	GOOS=linux GOARCH=arm64 go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o dist/$(BIN)-linux-arm64 ./cmd/qcc-panel
	cd dist && \
	  tar -czf $(BIN)-linux-amd64.tar.gz $(BIN)-linux-amd64 && \
	  tar -czf $(BIN)-linux-arm64.tar.gz $(BIN)-linux-arm64
	@echo
	@echo "Release archives:"
	@ls -lh dist/*.tar.gz
