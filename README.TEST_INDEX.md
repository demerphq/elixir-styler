# Test Index Feature

## Overview

The test index feature automatically generates and maintains a file-based index of ExUnit test metadata (tags, names, line numbers, doctests) during code formatting. This index enables efficient test file selection without compiling all test files, dramatically improving test execution performance for large test suites.

## Key Features

- **Automatic Index Generation**: Index is built automatically during `mix format` when styler processes test files
- **Per-File Indexes**: Each test file has its own index file for granular, fast updates
- **Incremental Updates**: Uses file modification times to only update changed files
- **Comprehensive Metadata**: Tracks test names, tags (module/describe/test level), line numbers, and doctests
- **Query Interface**: `mix test.index` task provides powerful filtering and reporting
- **Direct Test Execution**: Can execute filtered tests directly or output file lists
- **Integration Ready**: Designed for integration with `mix testy` or other test runners

## Architecture

### Components

1. **`Styler.Style.TestCollector`** (`lib/style/test_collector.ex`)
   - AST traversal module that collects test metadata during formatting
   - Extracts `@tag`, `@moduletag`, `@describetag`, `doctest` statements
   - Handles tag inheritance and scoping (module → describe → test)
   - Normalizes complex tag values to JSON-serializable format

2. **`Styler.TestIndex`** (`lib/styler/test_index.ex`)
   - Manages per-file index files in `_build/_test_index/`
   - Handles mtime-based incremental updates
   - Atomic writes using write-and-rename strategy
   - Stores relative paths for portability

3. **`Styler.TestIndex.Query`** (`lib/styler/test_index/query.ex`)
   - Shared filtering logic for querying index data
   - Supports filtering by paths, tags, name patterns, doctests
   - Handles cleanup of dead index files
   - Used by both `mix test.index` and `mix testy`

4. **`Mix.Tasks.Test.Index`** (`lib/mix/tasks/test.index.ex`)
   - Mix task for querying and executing tests using the index
   - Supports all `mix test` selection options
   - Provides summary and detail reporting modes
   - Can execute tests directly or output file lists

### Index File Format

Index files are stored as JSON in `_build/_test_index/` with a parallel directory structure to test files:

```
test/tiger/foo_test.exs → _build/_test_index/tiger/foo_test.json
```

**Directory Structure**:
- Base directory: `Mix.Project.build_path() |> Path.dirname() |> Path.join("_test_index")`
- Example: `_build/_test_index/` (independent of `MIX_ENV`)
- Path calculation: `Path.relative_to(test_file, base_dir)` where `base_dir` defaults to `"test"`
- File extension: Replace `.exs` with `.json`

**JSON Schema**:

```json
{
  "version": "1.0",
  "file": "test/tiger/foo_test.exs",
  "module_tags": [
    {"name": "async", "value": true}
  ],
  "tests": [
    {
      "name": "test something",
      "line": 5,
      "tags": [
        {"name": "slow"},
        {"name": "integration", "value": true}
      ]
    }
  ],
  "doctests": ["SomeModule"]
}
```

**Schema Specification**:

- **`version`** (required, string): Schema version, currently `"1.0"`
- **`file`** (required, string): Relative path to test file from project root (e.g., `"test/tiger/foo_test.exs"`)
- **`module_tags`** (optional, array): Module-level tags from `@moduletag` declarations
  - Omitted if empty array
  - Each tag is an object: `{"name": string, "value": any}` or `{"name": string}`
- **`tests`** (required, array): List of test definitions, sorted by line number
  - Each test has `name` (string), `line` (integer), and optionally `tags` (array)
  - `tags` omitted if empty array
- **`doctests`** (optional, array): List of module names (strings) from `doctest` statements
  - Omitted if empty array
  - Module names are strings without `Elixir.` prefix (e.g., `"SomeModule"` not `"Elixir.SomeModule"`)

**Tag Format**:

Tags are normalized to a consistent structure:
- **Simple tag**: `@tag :slow` → `{"name": "slow"}`
- **Tag with value**: `@tag async: true` → `{"name": "async", "value": true}`
- **Tag with number**: `@tag timeout: 5000` → `{"name": "timeout", "value": 5000}`
- **Tag with string**: `@tag skip: "reason"` → `{"name": "skip", "value": "reason"}`
- **Tag with atom value**: `@tag mode: :integration` → `{"name": "mode", "value": "integration"}` (atom converted to string)
- **Multiple tags**: `@tag [:slow, async: true]` → `[{"name": "slow"}, {"name": "async", "value": true}]`

**Tag Value Types** (JSON-compatible only):
- Booleans: `true`, `false`
- Numbers: integers and floats (e.g., `5000`, `1.5`)
- Strings: `"text"`
- Atoms: Converted to strings, `Elixir.` prefix removed (e.g., `:slow` → `"slow"`)
- Lists: Arrays of simple values (e.g., `[1, 2, 3]`)
- Keyword lists: Arrays of `{key, value}` tuples converted to objects (not used in current implementation)

**Complex AST nodes** in tag values are ignored - only simple JSON-serializable values are preserved.

**Key Points**:
- `file` path is relative to project root (portable across machines)
- Empty arrays (`module_tags`, `tags`, `doctests`) are omitted to reduce file size
- Tests are sorted by `line` number (ascending)
- Tag names are always strings (atoms converted, `Elixir.` prefix removed)
- Tag values are optional (omitted if `nil` or not present)

## Usage

### Index Generation

The index is automatically generated during `mix format`:

```bash
# Format all files (generates/updates index)
mix format

# Force index update (ignores mtime checks)
STYLER_FORCE_TEST_INDEX_UPDATE=1 mix format

# Enable diagnostic output
STYLER_TEST_INDEX_DEBUG=1 mix format
```

### Querying with `mix test.index`

**Execute filtered tests** (default behavior):
```bash
# Run tests matching tags
mix test.index --only integration
mix test.index --only slow --trace

# Run tests matching name pattern
mix test.index --name-pattern "user"

# Run tests with doctests
mix test.index --doctest

# Combine filters
mix test.index --only integration --exclude slow
```

**Output file list** (for use with other tools):
```bash
# List matching files
mix test.index --only integration --list

# Use with mix test
mix test $(mix test.index --only integration --list)
```

**Summary report**:
```bash
# Show summary of all test files
mix test.index --summary

# Show only empty files (0 tests)
mix test.index --summary --empty
```

**Detail report**:
```bash
# Show detailed test information
mix test.index --detail

# Show detail for specific files
mix test.index --detail test/specific_test.exs
```

**Cleanup**:
```bash
# Remove dead index files immediately
mix test.index --clean --summary

# Disable auto-cleanup (default: enabled, removes files >30 days old)
mix test.index --summary --auto-clean=false
```

### Configuration

Add to `.formatter.exs`:

```elixir
[
  import_deps: [:ecto, :phoenix],
  inputs: ["*.{ex,exs}", "priv/*/seeds.exs", "{config,lib,test}/**/*.{ex,exs}"],
  plugins: [Styler],
  subdirectories: ["apps/*"],
  styler: [
    test_index_enabled: true,        # Enable indexing (default: true)
    test_index_base_dir: "test"       # Base directory for test files (default: "test")
  ]
]
```

## Implementation Details

### Fork Maintenance

This is a fork of elixir-styler. All changes are marked with `# FORK: test index` comments to facilitate upstream synchronization:

- **Minimal changes**: Only essential modifications to existing code
- **Loose coupling**: Test index functionality is isolated and optional
- **Clear markers**: All fork-specific code is clearly marked
- **New modules**: Most functionality is in new modules, not modifications

### Tag Handling

The system correctly handles all ExUnit tag forms:

- **`@tag :slow`** → `{"name": "slow"}`
- **`@tag async: true`** → `{"name": "async", "value": true}`
- **`@tag timeout: 5000`** → `{"name": "timeout", "value": 5000}`
- **`@moduletag :integration`** → Applied to all tests in module
- **`@describetag skip: true`** → Applied to all tests in describe block
- **`@tag [:slow, async: true]`** → Multiple tags in one declaration

Tag inheritance follows ExUnit rules: module tags → describe tags → test tags.

### Incremental Updates

- Compares test file mtime with index file mtime
- Only updates if test file is newer or `STYLER_FORCE_TEST_INDEX_UPDATE=1`
- Uses atomic writes (write temp file, then rename) for safety
- Handles concurrent formatting processes gracefully

### Dead File Cleanup

- Index files for deleted test files are automatically cleaned up
- `--auto-clean` (default: true) removes files older than 30 days
- `--clean` removes dead files immediately
- Cleanup happens during index loading, not as a separate step

## Environment Variables

- **`STYLER_TEST_INDEX_DEBUG=1`**: Enable diagnostic output during indexing
- **`STYLER_FORCE_TEST_INDEX_UPDATE=1`**: Force index update regardless of mtime

## Files Changed/Added

### New Files
- `lib/style/test_collector.ex` - AST traversal and metadata collection
- `lib/styler/test_index.ex` - Index file management
- `lib/styler/test_index/query.ex` - Shared query/filtering logic
- `lib/mix/tasks/test.index.ex` - Mix task for querying index
- `test/style/test_collector_test.exs` - Tests for collector
- `test/styler/test_index_test.exs` - Tests for index management
- `test/mix/tasks/test.index_test.exs` - Tests for Mix task

### Modified Files
- `lib/styler.ex` - Integration hook for test collector
- `lib/styler/config.ex` - Configuration for test index
- `test/support/style_case.ex` - Updated for new return value

### Test Index Files (in `_build/_test_index/`)
- Generated automatically during tests
- Not committed to repository

## Future Integration

The index is designed for integration with `mix testy`:

- Auto-detection: `mix testy` can detect index presence and use it automatically
- Shared query logic: `Styler.TestIndex.Query` provides reusable filtering
- File filtering: Reduces compilation by filtering files before compilation

See `TESTY_INDEX_INTEGRATION_PLAN.md` (if present) for integration details.

## Performance

For large test suites (15k+ files):
- **Index generation**: ~1-2 seconds during `mix format`
- **Query performance**: Sub-second for filtering thousands of files
- **Storage**: ~1-2KB per test file (JSON format)
- **Update overhead**: Minimal (only changed files are updated)

## JSON File Specification

### Complete Schema

```typescript
interface TestIndex {
  version: "1.0";                    // Required: Schema version
  file: string;                      // Required: Relative path from project root
  module_tags?: Tag[];               // Optional: Module-level tags (omitted if empty)
  tests: Test[];                     // Required: Test definitions (sorted by line)
  doctests?: string[];              // Optional: Doctest module names (omitted if empty)
}

interface Tag {
  name: string;                      // Required: Tag name (atom converted to string)
  value?: boolean | number | string | string[];  // Optional: Tag value (JSON types only)
}

interface Test {
  name: string;                      // Required: Test name (from test "name" do ...)
  line: number;                      // Required: Line number (from AST metadata)
  tags?: Tag[];                      // Optional: Test-level tags (omitted if empty)
}
```

### File Naming Convention

**Index File Path Calculation**:
1. Get test file absolute path: `Path.expand(test_file_path)`
2. Get base directory (default: `"test"`): `base_dir = opts[:test_index_base_dir] || "test"`
3. Calculate relative path: `relative_path = Path.relative_to(test_file_path, Path.expand(base_dir))`
4. Get build base: `build_base = Path.dirname(Mix.Project.build_path())`
5. Build index directory: `index_dir = Path.join(build_base, "_test_index")`
6. Replace extension: `relative_index_path = String.replace_suffix(relative_path, ".exs", ".json")`
7. Final path: `Path.join(index_dir, relative_index_path)`

**Example**:
- Test file: `test/tiger/foo_test.exs`
- Base dir: `test`
- Relative: `tiger/foo_test.exs`
- Index dir: `_build/_test_index`
- Index file: `_build/_test_index/tiger/foo_test.json`

### AST Extraction Patterns

To reimplement index generation, you need to traverse the Elixir AST and extract:

#### 1. Module Tags (`@moduletag`)

**AST Pattern**: `{:@, meta, [{:moduletag, meta2, args}]}`

**Examples**:
- `@moduletag :slow` → `[{:moduletag, _, [:slow]}]`
- `@moduletag async: true` → `[{:moduletag, _, [[async: true]]}]`
- `@moduletag [:slow, timeout: 5000]` → `[{:moduletag, _, [[:slow, timeout: 5000]]}]`

**Extraction**: Extract tags from `args` (see Tag Extraction below)

#### 2. Describe Tags (`@describetag`)

**AST Pattern**: `{:@, meta, [{:describetag, meta2, args}]}`

**Examples**: Same as `@moduletag` but applies to all tests in describe block

**Extraction**: Extract tags from `args`, apply to all tests in nested describe/test blocks

#### 3. Test Tags (`@tag`)

**AST Pattern**: `{:@, meta, [{:tag, meta2, args}]}`

**Examples**: Same as `@moduletag` but applies only to the next test

**Extraction**: Extract tags from `args`, apply to the immediately following test

#### 4. Test Definitions (`test`)

**AST Pattern**: `{:test, meta, args}` where `args` is:
- `[name, [do: body]]` - 2 arguments
- `[name, context, [do: body]]` - 3 arguments (with context pattern match)

**Examples**:
- `test "name" do ... end` → `{:test, [line: 5], ["name", [do: ...]]}`
- `test "name", %{key: value} do ... end` → `{:test, [line: 5], ["name", %{...}, [do: ...]]}`

**Extraction**:
- `name`: Extract string from first argument (handles `{:__block__, _, [string]}`, `{:sigil_s, ...}`, raw strings)
- `line`: From `meta[:line]`
- `tags`: Combine module tags + describe tags (from stack) + pending test tags

#### 5. Describe Blocks (`describe`)

**AST Pattern**: `{:describe, meta, [name, [do: body]]}`

**Extraction**:
- Push describe block onto stack with empty tags
- When `@describetag` is encountered, update top of stack
- When test is encountered, combine tags from stack
- Pop stack when describe block ends

#### 6. Doctest Statements (`doctest`)

**AST Pattern**: `{:doctest, meta, args}`

**Examples**:
- `doctest SomeModule` → `[{:doctest, _, [{:__aliases__, _, [:SomeModule]}]}]`
- `doctest SomeModule, option: value` → `[{:doctest, _, [{:__aliases__, _, [:SomeModule]}, [option: value]]}]`
- `doctest Module1, Module2` → `[{:doctest, _, [{:__aliases__, _, [:Module1]}, {:__aliases__, _, [:Module2]}]}]`

**Extraction**:
- Extract module names from `args`
- Handle `{:__aliases__, meta, parts}` → join parts with `.`
- Handle `{:__block__, meta, [atom]}` → unwrap block
- Convert atoms to strings, remove `Elixir.` prefix
- Skip keyword list arguments (options)

### Tag Extraction Algorithm

Tags can appear in various AST forms depending on `token_metadata` option:

**Input Forms**:
1. Simple atom: `[:slow]`
2. Atom in block: `[{:__block__, meta, [:slow]}]`
3. Keyword list: `[[timeout: 5000]]`
4. Mixed list: `[[:slow, timeout: 5000]]`
5. Nested lists: `[[[timeout: 5000]]]`

**Extraction Steps**:

1. **Unwrap blocks**: `{:__block__, meta, [value]}` → `value`
2. **Handle nested lists**: If `[[...]]` with single element, unwrap inner list
3. **Normalize list**: Process each element:
   - `{:__block__, meta, [atom]}` → `atom`
   - `atom` → `atom`
   - `{key, value}` → Extract simple value, return `{key, value}` or skip if complex
   - Complex AST nodes → Skip (ignore)
4. **Filter simple values**: Only keep atoms, numbers, strings, booleans, simple lists
5. **Convert to tag format**: `atom` → `{"name": "atom"}`, `{key, value}` → `{"name": "key", "value": value}`

**Value Extraction**:
- Simple values: atoms, strings, numbers, booleans → keep as-is
- Lists: Recursively extract simple values, skip if any complex node found
- Tuples: Only `{key, value}` with atom key and simple value → convert to tag
- Complex nodes (maps, function calls, etc.) → skip

### Tag Inheritance Rules

Tags are inherited in this order (later override earlier):

1. **Module tags** (`@moduletag`) - Applied to all tests in module
2. **Describe tags** (`@describetag`) - Applied to all tests in describe block (nested describes accumulate)
3. **Test tags** (`@tag`) - Applied only to the immediately following test

**Implementation**:
- Maintain a `describe_stack` (list of describe blocks with their tags)
- When entering describe: push `%{tags: []}` onto stack
- When `@describetag` encountered: update top of stack's tags
- When test encountered: combine `module_tags + describe_stack_tags + pending_tags`
- When leaving describe: pop stack

### Incremental Update Logic

**Update Decision**:
1. Check if index file exists
2. If not exists → update
3. If exists:
   - Get test file mtime: `File.stat!(test_file_path).mtime`
   - Get index file mtime: `File.stat!(index_file_path).mtime`
   - Compare: if test file is newer → update
   - Check `STYLER_FORCE_TEST_INDEX_UPDATE` env var → if set, always update

**Atomic Write**:
1. Write JSON to temp file: `index_file_path <> ".tmp"`
2. Use `File.write!` to write JSON (pretty-printed)
3. Use `File.rename!` to atomically replace index file
4. This ensures index file is never in partial state

### Example Implementation Pseudocode

```elixir
defmodule TestIndex.Generator do
  def generate_index(test_file_path) do
    # Parse file
    ast = Code.string_to_quoted!(File.read!(test_file_path), token_metadata: true)
    
    # Initialize context
    ctx = %{
      test_info: %{
        module_tags: [],
        tests: [],
        describe_stack: [],
        pending_tags: [],
        doctests: []
      }
    }
    
    # Traverse AST
    zipper = Styler.Zipper.new(ast)
    ctx = traverse(zipper, ctx)
    
    # Build index data
    build_json(ctx.test_info, test_file_path)
  end
  
  defp traverse(zipper, ctx) do
    case Styler.Zipper.next(zipper) do
      {:done, _} -> ctx
      {node, rest} ->
        ctx = handle_node(node, ctx)
        traverse(rest, ctx)
    end
  end
  
  defp handle_node({{:@, _, [{:moduletag, _, args}]}, _}, ctx) do
    tags = extract_tags(args)
    update_in(ctx.test_info.module_tags, &(tags ++ &1))
  end
  
  defp handle_node({{:test, meta, args}, _}, ctx) do
    name = extract_test_name(args)
    line = meta[:line]
    tags = combine_tags(ctx.test_info)
    # ... add test to ctx.test_info.tests
  end
  
  # ... other handlers
end
```

## Limitations

- Only processes files formatted by styler (must run `mix format` to index)
- Complex AST nodes in tag values are ignored (only simple JSON types preserved)
- Index files are per-project (not shared across workspaces)
- Requires `jason` dependency (added automatically)
- Test names must be string literals (sigils supported: `~s"name"`, `~S"name"`)
- Line numbers come from AST metadata (requires `token_metadata: true` in parsing)

## Testing

All functionality is thoroughly tested:
- Unit tests for collector, index management, and query logic
- Integration tests for Mix task
- Edge cases: deleted files, concurrent updates, malformed data

Run tests:
```bash
mix test
```

