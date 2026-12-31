# TODO

Work to do now that the book is finished. One logical change per commit. Each commit must build and pass `zig build test`.

Items are ordered by priority within each section. Sections are ordered so that earlier work unblocks later work.

## 1. Test runner and exit codes

The official Lox test suite depends on these.

- [x] Exit with 65 for compile errors and 70 for runtime errors, instead of returning errors out of `main`
- [ ] Send compile and runtime errors to stderr, and flush stdout and stderr before printing them
- [x] Match the book's error message wording (for example "Unexpected character." instead of "Unexpected token.")
- [x] Match the stack trace format expected by `test.py`
- [x] Run the whole suite and sort failures into wording, real bugs, and tests that do not apply
- [x] Run the whole suite once with `DEBUG_STRESS_GC` enabled and the other flags off
- [x] `test/limit` (stack overflow, too many constants and locals): all 6 tests pass and none are skipped, so they stay in the suite

## 2. Known bugs and small fixes

- [ ] `Scope.init` names slot 0 "this" for the top-level script. It should only do so for methods and initializers
- [ ] `OP_GET_PROPERTY` and `OP_SET_PROPERTY` use `@panic` on a failed field `put`. Propagate the error instead
- [x] `init_string` is set only in `main`, so any other way of creating a VM crashes on the first class call
- [ ] `syntheticToken` uses `TOKEN_SUPER` for every synthetic token. Use an identifier token type
- [ ] `ObjUpvalue` prints a hardcoded "upvalue"
- [ ] Printing: fix the `<fn <script>>` double wrap and the null `function.name` case for the script

## 3. Tracking allocator and memory accounting

Several items collapse into one change.

- [ ] Rename `Heap.allocator` to `backing`, then add `Heap.allocator()` returning a `std.mem.Allocator` that tracks `bytes_allocated`. Build it on each call and never store it in a field
- [ ] Migrate one type at a time: string chars and closure upvalue slices, then object structs, then chunks, then the `globals` and `strings` tables
- [ ] Count instance field tables, class method tables and the table copied by `OP_INHERIT`
- [ ] Count function chunks (code and constants), so `next_gc` stops being approximate. This replaces the `chunk_bytes` idea
- [ ] Keep `gray_stack` on the backing allocator so collection bookkeeping is not counted
- [ ] Decide whether `VM.allocator` is still needed once the heap owns the tracked path
- [ ] Add a heap test for alloc, resize and free that checks the byte totals
- [ ] Verify the `std.mem.Allocator.VTable` signatures (including `remap`) against the 0.17 source before writing it

## 4. Errors

- [x] Replace `anyerror` with a named `CompileError` set (`block`, `whileStatement`, `forStatement` and `ifStatement` currently use `anyerror` to break an inferred-error-set cycle)
- [x] `binaryOp` returns `!void` and signals `error.RuntimeError`, handled in one place
- [ ] Define a native error set, and a context struct if natives need the heap
- [ ] Share the arity-mismatch error between `call()` and the native branch
- [ ] Decide whether to keep `std.debug.print` for debugging or pass an explicit `stderr_writer`
- [ ] Pass `std.Io.Writer` into every module that writes somewhere
- [ ] Expose `defineNative` on `LoxVm` once the native error set and public value type are designed

## 5. Naming and structure

- [ ] Rename module imports to lowercase module names (`ValueType`, `ChunkType`, `HeapType`, `ObjectType`)
- [ ] Consider a tagged `union(enum)` for `Value`, and drop the `OBJ_` and `TYPE_` prefixes
- [ ] Rename `setGlobal` and the define function to `assignGlobal` and `defineGlobal`
- [ ] Use `getPtr` in `assignGlobal` for a single lookup
- [ ] Consider renaming `Scope` to `FunctionCompiler`
- [ ] `defer`-restore `self.scope` in `functionBody`
- [ ] Extract a shared helper for the `OP_CLOSURE` disassembler arm and `constantInstruction`, and check the `{d:0>4}` zero padding
- [ ] Drop the redundant `upvalue_count` local in `functionBody`
- [ ] Move `captureUpvalue` and `closeUpvalues` into an `UpvalueList` type if `vm.zig` grows
- [ ] Make `blackenObject` private with a non-optional `*Obj`
- [ ] Unify GC log formats so they grep consistently, and move the "GC begin" log into `collectGarbage`
- [ ] Add a `collections` counter on `Heap` so VM-level tests can assert a collection ran
- [ ] Bound methods: the free arm and the receiver slot are covered by tests. Add a VM-level test that a stored bound method keeps its receiver alive
- [x] Add a `LoxVm` wrapper in `root.zig` as the public API, and make `main` a client of it

## 6. Tests

- [ ] Calls, recursion, arity errors, calling a non-function, stack overflow
- [ ] Closures: two independent counters, block exit, fresh variable per loop iteration, shared upvalue after close, nested capture, assignment through an upvalue
- [ ] Classes: set and get fields, undefined property, non-instance errors, field shadowing a method, the `init` return rules, `this` inside a closure
- [ ] Inheritance: inherited and overridden methods, `super` in a closure, `super.init` chains, inheriting from a non-class, inheriting from itself
- [ ] GC: `gc_closure_garbage.lox` (runtime `"one" + "two"` after `fn = nil`) and the `s = s + "abcdefghij"` loop for 2000 iterations
- [ ] VM-level tests for upvalue list ordering, if the list moves to its own type

## 7. Optional performance work

- [ ] Tighten the safepoint to allocating opcodes only, if profiling says so
- [ ] Cache the string hash in `ObjString` and use a custom context for the intern table, if a benchmark says so
- [ ] Let a REPL collect between lines (compile-time garbage currently waits for the first collection in `run`)
- [ ] NaN boxing: skipped on purpose, and `Value` stays a tagged struct

## 8. Documentation and reorganization (last)

- [ ] Add zig-doc comments to every `OpCode` variant: purpose, operand layout, stack effect. Add a `//!` overview of the encoding at the top of `chunk.zig`
- [ ] Reorder each file: types, init, public API, private helpers, tests last. One file per commit, checked with `git diff --color-moved`
- [ ] Add the `v1.0.0` row to the README version history once the tag exists

## Invariants to keep

These are not tasks. They are facts the code relies on, so a change that breaks one needs care.

- `OP_CLOSURE` fills every slot of a closure's upvalue slice before the closure can run, so `orelse unreachable` on `closure.upvalues[slot]` is safe. In the VM arm the closure is pushed before captures run, so it stays rooted
- `captureUpvalue` relies on the open list holding only open upvalues, so `closeUpvalues` must always unlink what it closes
- `functionBody` does not call `endScope`. `OP_RETURN` closes the frame with `closeUpvalues(slots)`, which closes parameters and top-level locals. Revisit if function exit changes
- `resetStack` closes all open upvalues before emptying the stack, so closures that survive a failed run keep their values
- `Local.is_captured` is set explicitly in `addLocal` and for slot 0, because locals are `undefined` and struct defaults never apply
- The 256 upvalue limit is checked in `addUpvalue` with a `u16` count, because a `u8` cannot hold 256
- The heap never collects by itself. The VM collects at the safepoint at the top of the dispatch loop, so nothing is swept in the middle of an instruction and the compiler needs no extra roots
- `collect()` marks globals, and the VM marks every other root (stack, frames, `open_upvalues`, `init_string`). Keep the contract in `collect()`'s doc comment in sync when roots change
- Inheritance copies the superclass table before the subclass body is compiled, so the subclass table is empty at that point and nothing is overwritten
- Upvalues are a tagged union (`open: usize` stack index or `closed: Value`), so nothing depends on the VM's address
- `VirtualMachine.init` returns by value, so nothing in the VM or heap may point back into the struct
