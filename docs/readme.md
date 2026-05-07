# Read Write Evaluation

This tool is designed to help engineers manage LLM interactions. This
tool is a collection of command line tools and knowledge base for
working with LLM agents.

This tool focused on three primary sources of information important to
software engineers when working with LLM agents.

- Markdown files with metadata, skills
- Code bases as another source of knowledge
- Coding agents traces

## Storage

Uses DuckDB for storage.

## Usage

Top level command.

```bash
rwe --help
```

## Daily Journal

This sub command is designed to track what you work on a daily basis.


```bash
rwe day curent record ""
```

### Yesterday

Review Anki

## Logic

A collection of Logic tools for working with natural language. We use
clojure.logic and a natural lanaguage parsing tool to validate your
prompts, LLM output and anything else you need.

## Trace

Coding agents projects JSONL files of interactions, tool calls and
file edits. These JSONL files can be imported into RWE. They allow


### Trace Import

```bash
rwe trace import --file bad-codiing-session.jsonl
```

### Trace Review

```bash
rwe trace review
```

## Facts

### Facts Record

```bash
rwe fact record --file path/path.txt
```

### Facts Search

```bash
rwe fact search "malli"
```

## Skills

### Skills Index

### Skills Read

## Prompts

### Prompts Read

### Prompts Write

## Code

A collection of tools designed to read and summarize software files
for humans and LLM agents

## Code Summarize

This tool summarizes a code module for an LLM or human

```bash
rwe code summarize src/rwe/main.clj
rwe code summarize example/python-example.py
rwe code summarize example/javascript-example.js
rwe code summarize example/typescript-example.ts
```

## Install

This tool runs on the GraalVM and compiles to a native binary. It is
written in Clojure and requires the Clojure's tools.

We use [sdkman](https://sdkman.io/)

```bash
brew install clojure
```
