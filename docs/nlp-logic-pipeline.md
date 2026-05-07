# NLP + Logic Pipeline

## Overview

This project implements a natural language processing and logic
validation pipeline that compiles to a native binary using GraalVM.

## Architecture

### Step 1: Parse with OpenNLP

The `clojure-opennlp` library wraps Apache OpenNLP to extract structure from text:
- **Tokenization** — breaks text into words
- **POS tagging** — assigns grammatical labels (noun, verb, etc.)
- **Chunking** — groups tokens into phrases (noun phrases, verb phrases)

### Step 2: Validate with core.logic

Extracted concepts are fed into `clojure.core.logic` for pattern matching and reasoning:
- Facts are generated from parsed SVO (subject-verb-object) structure
- A knowledge base contains known valid patterns
- Queries validate whether extracted patterns match known facts or are unrecognized

## Build Process

### Uberjar
```bash
just build
```
Produces `target/read-write-eval-<version>-standalone.jar`

### GraalVM Native Binary
```bash
just native
```
Compiles the uberjar to a native executable `rwe` (~150MB). Requires GraalVM with `native-image` installed.

## Usage

```bash
./rwe "The cat sat on the mat."
```

Output includes:
- `:parsed` — extracted subject, verb, object
- `:facts` — generated facts from the parsed structure
- `:validation` — `:valid`, `:structurally-valid`, or `:unrecognized`
- `:pending-actions` — actions requiring attention from the knowledge base

## Key Files

- `src/rwe/main.clj` — Entry point
- `src/rwe/nlp_logic.clj` — NLP parsing and logic validation
- `models/` — OpenNLP model files (en-sent.bin, en-token.bin, en-pos-maxent.bin, en-chunker.bin)
- `build.clj` — Clojure tools.build configuration
- `justfile` — Build commands
