# Tree-sitter grammar setup
# Download and compile the tree-sitter-clojure grammar into a shared library
tree-sitter-download:
	@mkdir -p native/src/tree_sitter
	@curl -sL "https://raw.githubusercontent.com/yogthos/tree-sitter-clojure/main/src/parser.c" -o native/src/parser.c
	@curl -sL "https://raw.githubusercontent.com/yogthos/tree-sitter-clojure/main/src/tree_sitter/parser.h" -o native/src/tree_sitter/parser.h
	@echo "Downloaded tree-sitter-clojure grammar"

# Download bash grammar
tree-sitter-bash-download:
	@mkdir -p native/bash/src/tree_sitter
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-bash/master/src/parser.c" -o native/bash/src/parser.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-bash/master/src/scanner.c" -o native/bash/src/scanner.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-bash/master/src/tree_sitter/parser.h" -o native/bash/src/tree_sitter/parser.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-bash/master/src/tree_sitter/array.h" -o native/bash/src/tree_sitter/array.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-bash/master/src/tree_sitter/alloc.h" -o native/bash/src/tree_sitter/alloc.h
	@echo "Downloaded tree-sitter-bash grammar"

# Download TypeScript grammar (TS + TSX)
tree-sitter-typescript-download:
	@mkdir -p native/typescript/common native/typescript/typescript/src/tree_sitter native/typescript/tsx/src/tree_sitter
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/common/scanner.h" -o native/typescript/common/scanner.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/typescript/src/parser.c" -o native/typescript/typescript/src/parser.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/typescript/src/scanner.c" -o native/typescript/typescript/src/scanner.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/typescript/src/tree_sitter/parser.h" -o native/typescript/typescript/src/tree_sitter/parser.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/typescript/src/tree_sitter/array.h" -o native/typescript/typescript/src/tree_sitter/array.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/typescript/src/tree_sitter/alloc.h" -o native/typescript/typescript/src/tree_sitter/alloc.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/tsx/src/parser.c" -o native/typescript/tsx/src/parser.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/tsx/src/scanner.c" -o native/typescript/tsx/src/scanner.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/tsx/src/tree_sitter/parser.h" -o native/typescript/tsx/src/tree_sitter/parser.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/tsx/src/tree_sitter/array.h" -o native/typescript/tsx/src/tree_sitter/array.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-typescript/master/tsx/src/tree_sitter/alloc.h" -o native/typescript/tsx/src/tree_sitter/alloc.h
	@echo "Downloaded tree-sitter-typescript and tree-sitter-tsx grammars"

# Download Python grammar
tree-sitter-python-download:
	@mkdir -p native/python/src/tree_sitter
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-python/master/src/parser.c" -o native/python/src/parser.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-python/master/src/scanner.c" -o native/python/src/scanner.c
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-python/master/src/tree_sitter/parser.h" -o native/python/src/tree_sitter/parser.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-python/master/src/tree_sitter/array.h" -o native/python/src/tree_sitter/array.h
	@curl -sL "https://raw.githubusercontent.com/tree-sitter/tree-sitter-python/master/src/tree_sitter/alloc.h" -o native/python/src/tree_sitter/alloc.h
	@echo "Downloaded tree-sitter-python grammar"

# Compile the grammar into a dynamic library (macOS/Unix)
tree-sitter-compile-macos:
	gcc -shared -fPIC -O2 -I/opt/homebrew/include -I./native/src -o ./native/libtree-sitter-clojure.dylib ./native/src/parser.c
	@echo "Compiled libtree-sitter-clojure.dylib"

# Compile bash grammar (macOS/Unix)
tree-sitter-bash-compile-macos:
	gcc -shared -fPIC -O2 -I/opt/homebrew/include -I./native/bash/src/tree_sitter -o ./native/bash/libtree-sitter-bash.dylib ./native/bash/src/parser.c ./native/bash/src/scanner.c
	@echo "Compiled libtree-sitter-bash.dylib"

# Compile TypeScript grammar (macOS/Unix)
tree-sitter-typescript-compile-macos:
	gcc -shared -fPIC -O2 -I/opt/homebrew/include -I./native/typescript/typescript/src -o ./native/typescript/libtree-sitter-typescript.dylib ./native/typescript/typescript/src/parser.c ./native/typescript/typescript/src/scanner.c
	gcc -shared -fPIC -O2 -I/opt/homebrew/include -I./native/typescript/tsx/src -o ./native/typescript/libtree-sitter-tsx.dylib ./native/typescript/tsx/src/parser.c ./native/typescript/tsx/src/scanner.c
	@echo "Compiled libtree-sitter-typescript.dylib and libtree-sitter-tsx.dylib"

# Compile Python grammar (macOS/Unix)
tree-sitter-python-compile-macos:
	gcc -shared -fPIC -O2 -I/opt/homebrew/include -I./native/python/src/tree_sitter -o ./native/python/libtree-sitter-python.dylib ./native/python/src/parser.c ./native/python/src/scanner.c
	@echo "Compiled libtree-sitter-python.dylib"

# Compile for Linux (alternative)
tree-sitter-compile-linux:
	gcc -shared -fPIC -O2 -I/usr/include -I./native/src -o ./native/libtree-sitter-clojure.so ./native/src/parser.c
	@echo "Compiled libtree-sitter-clojure.so"

# Full tree-sitter setup download + compile
tree-sitter-setup: tree-sitter-download tree-sitter-compile-macos
	@echo "Tree-sitter Clojure grammar ready in ./native/"

# Full bash setup
tree-sitter-bash-setup: tree-sitter-bash-download tree-sitter-bash-compile-macos
	@echo "Tree-sitter Bash grammar ready in ./native/bash/"

# Full TypeScript setup (TS + TSX)
tree-sitter-typescript-setup: tree-sitter-typescript-download tree-sitter-typescript-compile-macos
	@echo "Tree-sitter TypeScript grammars ready in ./native/typescript/"

# Full Python setup
tree-sitter-python-setup: tree-sitter-python-download tree-sitter-python-compile-macos
	@echo "Tree-sitter Python grammar ready in ./native/python/"

# Clean tree-sitter artifacts
tree-sitter-clean:
	rm -rf native/src native/*.dylib native/*.so native/bash native/typescript native/python

# Run the main application
main *ARGS:
	clojure -M:treesitter -m e.engine.main {{ ARGS }}

# Parse clojure source code example (requires tree-sitter-setup)
parse *SOURCE:
	clojure -M:treesitter -m e.engine.main ./native/libtree-sitter-clojure.dylib tree_sitter_clojure {{ SOURCE }}

# Parse bash source code (requires tree-sitter-bash-setup)
parse-bash *SOURCE:
	clojure -M:treesitter -m e.engine.main ./native/bash/libtree-sitter-bash.dylib tree_sitter_bash {{ SOURCE }}

# Parse TypeScript source code (requires tree-sitter-typescript-setup)
parse-ts *SOURCE:
	clojure -M:treesitter -m e.engine.main ./native/typescript/libtree-sitter-typescript.dylib tree_sitter_typescript {{ SOURCE }}

# Parse TSX source code (requires tree-sitter-typescript-setup)
parse-tsx *SOURCE:
	clojure -M:treesitter -m e.engine.main ./native/typescript/libtree-sitter-tsx.dylib tree_sitter_tsx {{ SOURCE }}

# Parse Python source code (requires tree-sitter-python-setup)
parse-python *SOURCE:
	clojure -M:treesitter -m e.engine.main ./native/python/libtree-sitter-python.dylib tree_sitter_python {{ SOURCE }}

# Start the nREPL server
nrepl:
	clojure -M:jvm-base:dev:nrepl

# Run the tests
test:
	clojure -M:jvm-base:dev -m kaocha.runner

outdated:
    clojure -M:dev -m antq.core

fmt-check:
    clojure -M:dev -m cljfmt.main check

fmt:
    clojure -M:dev -m cljfmt.main fix

lint:
    clojure -M:dev -m clj-kondo.main --lint dev src test

# Build the uberjar
build:
	clojure -T:build uber

# Clean build artifacts
clean:
	clojure -T:build clean

# Build GraalVM native binary (requires GraalVM with native-image installed)
native: build
	native-image -jar "$(ls target/read-write-eval-*-standalone.jar)" --no-fallback -H:+ReportExceptionStackTraces --initialize-at-build-time --initialize-at-run-time=org.bytedeco.javacpp.Pointer -O3 -o rwe

# Run all commands
all: outdated fmt-check lint test
