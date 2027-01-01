# AGENTS.md

Grace is a self-hosted systems and web programming language whose compiler ([compiler/](compiler/)), native runtime, and standard library ([std/](std/)) are written in Grace. It generates x86-64, ARM64, and WebAssembly directly and writes ELF, Mach-O, and PE executables without an external C compiler or linker.

## Keeping Design & Grammar Docs in Sync

Whenever a code change alters Grace's language design, syntax, semantics, memory/ABI representation, ownership or RAII rules, effect/error/concurrency model, static verifier/contracts, metaprogramming, package manifest, FFI, standard library laws, targets, caching, compiler pipeline, or CLI, **update the affected specification and guide Markdown files in the same change**:

- **[GRACE.md](GRACE.md)** — Design & formal EBNF grammar specification (annotated with current compiler status).
- **[DESIGN.md](DESIGN.md)** — Architecture pillars, language surface reference, target comparison, and implementation status/roadmap.
- **User guides & stdlib overview** — [docs/](docs/), [STDLIB.md](STDLIB.md), and [README.md](README.md).

### Rules for Updating `GRACE.md` and `DESIGN.md`

1. **Preserve the distinction between implemented, intentionally evolved, and proposed.** Both files serve as Grace's overarching design specification with explicit implementation-status notes. When an implementation lands a previously proposed feature, move it from *Proposed* to *Implemented*. When an implementation intentionally diverges from the original v0.1 spec (different syntax, representation, default, or architecture), update both the EBNF/tables and the section status note so there are no contradictions.
2. **Never leave silently-changed or silently-dropped behavior undocumented.** If the parser accepts syntax that is stubbed or discarded (or turns a stub into a real check/diagnostic), update the `Parser Status` / section status notes in `GRACE.md` and `DESIGN.md`.
3. **Bump the status version on releases.** Whenever `GRACE_VERSION` in [compiler/embedded.grace](compiler/embedded.grace) and [package.grace](package.grace) is bumped, update the `v0.x.y` status annotations in `GRACE.md` and `DESIGN.md` to match. See [RELEASING.md](RELEASING.md) for the full local build and GitHub Release process.
4. **Keep `site/` compatibility intact.** [site/content.grace](site/content.grace) embeds `DESIGN.md`, `GRACE.md`, and `STDLIB.md` directly via `include_str(...)` and rewrites relative links (`docs/*.md`, `examples/`, `std/`, `STDLIB.md`). Keep headings, anchor links, and code fences balanced, and verify with `./build/grace check site/app.grace`.

### Change-to-Docs Mapping

| Area Changed | Files to Check & Update |
| --- | --- |
| Lexer, tokens, parser, grammar (`compiler/tokens.grace`, `lexer.grace`, `parser.grace`, `ast.grace`) | [GRACE.md](GRACE.md) (§§2–4), [DESIGN.md](DESIGN.md) (§4), [docs/tour.md](docs/tour.md) |
| Types, generics, traits, `dyn Trait`, ABI/memory layout (`compiler/mono.grace`, `mir_lower.grace`, `std/rt_str.grace`, `std/simd.grace`) | [GRACE.md](GRACE.md) (§5), [DESIGN.md](DESIGN.md) (Pillars 1 & 4), [docs/systems.md](docs/systems.md) |
| Ownership, provenance, arenas, RAII / `__drop`, `must` (`compiler/checker.grace`, `mir_own.grace`, `mir_lower.grace`) | [GRACE.md](GRACE.md) (§§6–7), [DESIGN.md](DESIGN.md) (Pillars 1 & 3), [docs/ownership.md](docs/ownership.md) |
| Algebraic effects, handlers, errors, concurrency (`compiler/effects_lower.grace`, `std/effects*.grace`, `std/memfs.grace`, `std/rt_core.grace`, `std/sync*.grace`, `std/thread.grace`) | [GRACE.md](GRACE.md) (§8), [DESIGN.md](DESIGN.md) (Pillar 2), [docs/effects.md](docs/effects.md) |
| DBM static verifier, `requires`/`ensures`, refined types, `--checked-arith` (`compiler/checker.grace`, `mir_lower.grace`) | [GRACE.md](GRACE.md) (§§9, 12), [DESIGN.md](DESIGN.md) (Pillars 4–5), [docs/verification.md](docs/verification.md) |
| `@derive`, `comptime`, `include_str`, tagged literals, View DSL (`compiler/derive.grace`, `view_dsl.grace`, `parser.grace`) | [GRACE.md](GRACE.md) (§§3, 10), [DESIGN.md](DESIGN.md) (Pillar 8, §4), [docs/comptime.md](docs/comptime.md), [docs/guide-web-ui.md](docs/guide-web-ui.md) |
| Modules, visibility, `package.grace` / `grace.lock`, capabilities, FFI (`compiler/pkg.grace`, `parser.grace`, `checker.grace`, linkers) | [GRACE.md](GRACE.md) (§§3.10, 11), [DESIGN.md](DESIGN.md) (Pillars 6–7), [docs/guide-packages.md](docs/guide-packages.md), [docs/systems.md](docs/systems.md) |
| Compiler pipeline, targets, caches, `--supercompile`, CLI (`compiler/main.grace`, `native*.grace`, `mir_wasm.grace`, `std/rt_island.grace`, linkers) | [GRACE.md](GRACE.md) (§13), [DESIGN.md](DESIGN.md) (Pillar 8, §6), [docs/guide-build.md](docs/guide-build.md), [README.md](README.md) |
| Standard library modules, collections, hashing, testing/verification (`std/*.grace`) | [GRACE.md](GRACE.md) (§12), [DESIGN.md](DESIGN.md) (Pillar 4), [STDLIB.md](STDLIB.md), and generated `docs/std/*.md` |
| Showcase programs (`examples/*.grace`) | [DESIGN.md](DESIGN.md) (§6), [README.md](README.md) |

## Build & Verification Notes

- **Embedded stdlib & runtime:** [compiler/embedded.grace](compiler/embedded.grace) embeds `std/*.grace` and `runtime/ui_web_host.js` via `include_str(...)`. Rebuild the compiler before testing changes to `std/` or `runtime/` through imports.
- **Common commands:**

```sh
sh bootstrap/build.sh                                             # build ./build/grace from the host seed
sh bootstrap/build.sh --verify                                    # self-compile fixed-point check + full host test suite
./build/grace check site/app.grace                                # verify embedded docs (GRACE.md, DESIGN.md, STDLIB.md)
./build/grace test tests/compiler_tests.grace                     # run a focused test suite
GRACE_TEST_BIN="$PWD/build/grace" ./build/grace test tests/day_to_day_tests.grace
```
