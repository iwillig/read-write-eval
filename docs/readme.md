# Read Write Evaluation

This tool is designed to help engineers manage LLM interactions. This
tool is a collection of command line tools and knowledge base for
working with LLM agents.

This tool focused on three primary sources of information important to
software engineers when working with LLM agents.

- Markdown files with metadata, skills
- Code bases as another source of knowledge
- Coding agents traces

## Usage

```bash
rwe --help
```

## Facts

### Facts Record

### Facts Index

### Facts Search

### Facts Query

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

This tool runs on the GraalVM and compiles to a native binary.
