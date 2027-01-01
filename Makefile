SHELL := /bin/bash
APP := build/Bamboo Live Translation.app

.PHONY: app app-debug run dmg models test cli mcp clean

## Build the release app bundle (Rust core + SwiftUI app)
app:
	./scripts/build-app.sh release

## Faster build for development (unoptimised Swift, debug Rust core)
app-debug:
	./scripts/build-app.sh debug

## Build and launch
run: app
	open "$(APP)"

## Build the app and wrap it in a DMG
dmg: app
	./scripts/build-dmg.sh

## Download essential models from the command line (the app can also do this in its Models drawer)
models:
	./scripts/fetch-models.sh

## Run the Rust core unit tests
test:
	cargo test -p bamboo-core

## Build the developer CLI (transcribe / translate / speak / live-sim)
cli:
	cargo build --release -p bamboo-cli

## Build the MCP stdio server (tools for agents)
mcp:
	MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release -p bamboo-mcp

clean:
	rm -rf build target
