# zlox

![Zig](https://img.shields.io/badge/Zig-0.17.0-orange)
![Language](https://img.shields.io/badge/language-Lox-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Version](https://img.shields.io/github/v/tag/JourneyCodesAyush/zlox?label=version&color=purple)
![Status](https://img.shields.io/badge/status-feature--complete-teal)

zlox is a bytecode virtual machine for the Lox programming language, written in Zig.

It follows Part III of Robert Nystrom's [Crafting Interpreters](https://craftinginterpreters.com), which implements the C interpreter, clox. The original C implementation is reimplemented in Zig, with particular attention to explicit allocator ownership, memory management, and Zig's language features.

The goal is to understand how a compiler, bytecode virtual machine, object system, and garbage collector fit together by building one from the ground up.

---

## Table of Contents

- [zlox](#zlox)
  - [Table of Contents](#table-of-contents)
  - [Overview](#overview)
  - [Features](#features)
  - [Quick Start](#quick-start)
    - [Prerequisites](#prerequisites)
    - [Build](#build)
    - [Run](#run)
    - [Run Tests](#run-tests)
  - [Examples](#examples)
    - [Variables and Expressions](#variables-and-expressions)
    - [Control Flow](#control-flow)
    - [Functions and Closures](#functions-and-closures)
    - [Classes and Inheritance](#classes-and-inheritance)
  - [Debugging](#debugging)
  - [Architecture](#architecture)
    - [Compiler and Bytecode](#compiler-and-bytecode)
    - [Virtual Machine](#virtual-machine)
    - [Heap and Objects](#heap-and-objects)
    - [Garbage Collection](#garbage-collection)
    - [Closures and Upvalues](#closures-and-upvalues)
    - [Classes and Methods](#classes-and-methods)
  - [Differences from Crafting Interpreters](#differences-from-crafting-interpreters)
  - [Version History](#version-history)
  - [Project Structure](#project-structure)
  - [Development Guide](#development-guide)
    - [Building](#building)
    - [Running Unit Tests](#running-unit-tests)
    - [Testing Garbage Collection](#testing-garbage-collection)
    - [Adding Language Features](#adding-language-features)
  - [Known Limitations](#known-limitations)
  - [Acknowledgements](#acknowledgements)
  - [License](#license)
  - [Author](#author)

---

## Overview

zlox implements the Lox language using a single-pass compiler and a stack-based bytecode virtual machine.

Unlike a tree-walk interpreter, which evaluates an abstract syntax tree directly, zlox compiles source code into bytecode instructions and executes those instructions on a virtual machine.

The implementation covers the language features through the Classes and Inheritance chapters of Crafting Interpreters.

---

## Features

- **Scanner:** Lexical analysis and tokenization.
- **Compiler:** Single-pass Pratt parser and bytecode generation.
- **Bytecode:** Instruction chunks, constant pools, and disassembly.
- **Virtual Machine:** Stack-based execution with call frames.
- **Values:** Tagged value representation for Lox types.
- **Strings:** Heap-allocated strings with string interning.
- **Variables:** Global and local variables with block scoping.
- **Control Flow:** `if`, `else`, `while`, `for`, logical AND and OR.
- **Functions:** Function declarations, calls, returns, and native functions.
- **Closures:** Captured variables through open and closed upvalues.
- **Garbage Collection:** Mark-and-sweep garbage collector.
- **Classes:** Classes, instances, methods, initializers, and `this`.
- **Inheritance:** Single inheritance and `super`.
- **Method Dispatch:** Direct invocation through `OP_INVOKE` and `OP_SUPER_INVOKE`.

---

## Quick Start

### Prerequisites

- Zig 0.17.0
- Git

Clone the repository:

```bash
git clone https://github.com/JourneyCodesAyush/zlox.git
cd zlox
```

### Build

Build the interpreter:

```bash
zig build
```

### Run

Start the interactive REPL:

```bash
zig-out/bin/zlox
```

Execute a Lox script:

```bash
zig-out/bin/zlox script.lox
```

### Run Tests

Run the Zig unit tests:

```bash
zig build test
```

---

## Examples

### Variables and Expressions

```lox
var language = "Lox";
var version = 10;

print language;
print version;

var result = (10 + 20) * 2;
print result;
```

### Control Flow

```lox
var i = 0;

while (i < 5) {
    print i;
    i = i + 1;
}

for (var j = 0; j < 5; j = j + 1) {
    print j;
}
```

### Functions and Closures

```lox
fun makeCounter() {
    var count = 0;

    fun increment() {
        count = count + 1;
        print count;
    }

    return increment;
}

var counter = makeCounter();

counter();
counter();
counter();
```

The returned function retains access to `count` even after `makeCounter()` has returned.

### Classes and Inheritance

```lox
class Animal {
    init(name) {
        this.name = name;
    }

    speak() {
        print this.name;
    }
}

class Dog < Animal {
    speak() {
        super.speak();
        print "Woof!";
    }
}

var dog = Dog("Buddy");
dog.speak();
```

---

## Debugging

zlox provides four compile-time debug flags. All are disabled by default.

| Flag                    | Effect                                                 |
| ----------------------- | ------------------------------------------------------ |
| `DEBUG_TRACE_EXECUTION` | Prints the stack and every instruction as it executes. |
| `DEBUG_PRINT_CODE`      | Disassembles functions after compilation.              |
| `DEBUG_STRESS_GC`       | Requests garbage collection at every safepoint.        |
| `DEBUG_LOG_GC`          | Logs allocations, marking, and object deallocation.    |

These flags are defined in `src/common.zig`.

**Memory-related development:** After modifying memory management, object allocation, or reference handling, run tests with `DEBUG_STRESS_GC` enabled. This helps expose objects that are not correctly rooted or marked.

---

## Architecture

### Compiler and Bytecode

The compiler uses a single-pass Pratt parser to translate Lox source code into bytecode.

Rather than building a complete AST, it parses expressions and emits instructions directly into bytecode chunks.

The compiler handles:

- Operator precedence and associativity.
- Constant pool management.
- Variable resolution.
- Local scopes.
- Function compilation.
- Closure and upvalue resolution.
- Class declarations and method compilation.

### Virtual Machine

The VM executes compiled bytecode using a stack-based execution model.

Its responsibilities include:

- Instruction dispatch.
- Operand and value stack management.
- Function calls and returns.
- Call frame management.
- Global and local variable access.
- Closure execution.
- Method and property dispatch.
- Garbage collection safepoints.

### Heap and Objects

A single `Heap` owns the allocator and manages the lifetime of allocated objects.

It maintains:

- The list of allocated objects.
- The string intern table.
- The global variables table.
- Heap allocation accounting.

Every heap object embeds an [`Obj`](src/object.zig) header. Concrete object types are recovered using [`@fieldParentPtr`](https://ziglang.org/documentation/0.17.0/).

Lox values hold non-owning pointers to object headers.

Strings are interned, allowing identical strings to share the same allocation. Globals are keyed by interned string pointers, avoiding repeated hashing of string contents during global lookups.

### Garbage Collection

zlox implements a mark-and-sweep garbage collector.

The heap does not trigger collection immediately when an allocation occurs. Instead, allocation updates accounting and requests collection when the configured threshold is reached.

The VM performs collection at safepoints at the top of the instruction dispatch loop.

This design ensures that collection cannot happen in the middle of an instruction. Consequently, the compiler does not need to maintain additional temporary GC roots for intermediate instruction execution.

The collector identifies reachable objects, traces their references, and frees unreachable allocations during sweeping.

### Closures and Upvalues

Closures allow functions to capture variables from their enclosing lexical scopes.

Captured variables are represented using upvalues:

- **Open upvalues:** Point to local variables that are still on the VM stack.
- **Closed upvalues:** Store the captured value after the original stack variable leaves scope.

Open upvalues are maintained in a sorted list so multiple closures can share the same captured variable.

When a captured variable leaves scope, its upvalue is closed and retains its value independently of the original stack slot.

### Classes and Methods

Classes are represented as heap objects containing a methods table.

The implementation supports:

- Class declarations.
- Instance creation.
- Properties and fields.
- Method binding and invocation.
- Initializers through `init`.
- Instance access through `this`.
- Single inheritance.
- Parent method access through `super`.

Inheritance copies the superclass methods table into the subclass before the subclass body is compiled.

Direct method invocation through `OP_INVOKE` and `OP_SUPER_INVOKE` avoids unnecessary bound-method allocations during method calls.

---

## Differences from Crafting Interpreters

zlox follows the design of Crafting Interpreters, but makes several implementation choices specific to Zig.

| Area                    | Crafting Interpreters                   | zlox                                                    |
| ----------------------- | --------------------------------------- | ------------------------------------------------------- |
| Implementation language | C                                       | Zig                                                     |
| Memory management       | Explicit allocation and manual cleanup  | Explicit allocator ownership with a managed object heap |
| Hash tables             | Hand-written table implementation       | Zig standard library hash maps                          |
| Value representation    | Tagged values, with optional NaN boxing | Tagged struct                                           |
| Garbage collection      | Mark-and-sweep                          | Mark-and-sweep with VM safepoints                       |
| Method invocation       | Bound method and invocation mechanisms  | Includes direct invocation opcodes                      |

The NaN boxing optimization described in the book is intentionally omitted. Values remain represented as a tagged struct.

Since Zig's standard library hash maps are used instead of the book's hand-written hash table, the corresponding custom hashing optimization is not applicable.

Other implementation and output differences include:

- Classes print as `<class Name>`.
- Instances print as `<instance Name>`.
- Runtime errors include stack traces with line numbers.

---

## Version History

Development is organized into tagged milestones, with each tag representing a completed implementation stage.

| Version   | Milestone                                             |
| --------- | ----------------------------------------------------- |
| `v0.1.0`  | Bytecode chunks, value types, and disassembler        |
| `v0.2.0`  | Virtual machine and arithmetic bytecode execution     |
| `v0.3.0`  | Scanner, Pratt compiler, REPL, and expression support |
| `v0.4.0`  | Strings, object model, heap, and string interning     |
| `v0.5.0`  | Statements, error recovery, and global variables      |
| `v0.6.0`  | Local variables, block scopes, and control flow       |
| `v0.7.0`  | Functions, calls, returns, and native functions       |
| `v0.8.0`  | Closures and upvalues                                 |
| `v0.9.0`  | Mark-and-sweep garbage collector                      |
| `v0.10.0` | Classes, methods, initializers, and inheritance       |

The tagged commits provide checkpoints throughout the development of the interpreter.

---

## Project Structure

```text
zlox/
├── src/
│   ├── main.zig       # Entry point, REPL and file runner
│   ├── scanner.zig    # Lexical scanner
│   ├── compiler.zig   # Pratt compiler and bytecode generation
│   ├── chunk.zig      # Opcodes and bytecode chunks
│   ├── vm.zig         # Virtual machine and call frames
│   ├── value.zig      # Lox values and printing
│   ├── object.zig     # Heap object types
│   ├── heap.zig       # Allocation, interning and GC
│   ├── debug.zig      # Bytecode disassembler
│   ├── natives.zig    # Native functions
│   └── common.zig     # Debug configuration
│
├── docs/
│   └── language.md    # Lox language documentation
│
├── build.zig
├── build.zig.zon
├── test.py
├── LICENSE
└── README.md
```

For the language syntax and supported constructs, see [docs/language.md](docs/language.md).

---

## Development Guide

### Building

```bash
zig build
```

### Running Unit Tests

```bash
zig build test
```

### Testing Garbage Collection

When modifying object allocation, references, closures, or other memory-related code, enable `DEBUG_STRESS_GC` and run tests.

This requests collection at every safepoint and helps identify incorrect object-lifetime assumptions.

### Adding Language Features

The compiler and VM are the primary places to extend the language.

A typical feature involving a new language construct may require changes to:

- `scanner.zig` for new tokens or keywords.
- `compiler.zig` for parsing and bytecode generation.
- `chunk.zig` for new opcodes.
- `vm.zig` for instruction execution.

Changes involving heap objects may also require updates to `object.zig`, `heap.zig`, and the garbage collector's marking logic.

---

## Known Limitations

- The implementation covers the language through the Classes and Inheritance chapters of Crafting Interpreters.
- NaN boxing is intentionally not implemented.
- The implementation supports single inheritance rather than multiple inheritance.
- The standard library is limited to the native functionality implemented by the project.
- The implementation prioritizes understanding compiler and VM internals over production-oriented runtime features.

---

## Acknowledgements

This project is a reimplementation of the bytecode virtual machine from [Crafting Interpreters](https://craftinginterpreters.com) by Robert Nystrom.

The book is an excellent resource for understanding interpreters, compilers, virtual machines, and programming language implementation.

---

## License

MIT. See [LICENSE](LICENSE).

---

## Author

Made with &hearts; by [JourneyCodesAyush](https://github.com/journeycodesayush).
