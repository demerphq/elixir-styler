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

**JSON Structure**:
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

**Key Points**:
- `file` path is relative to project root (portable)
- Empty arrays (`module_tags`, `tags`, `doctests`) are omitted
- Tags are normalized: `{"name": "tag_name", "value": value}` (value optional)
- Tests are sorted by line number
- Complex AST nodes in tag values are ignored (only simple JSON types)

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

## Limitations

- Only processes files formatted by styler (must run `mix format` to index)
- Complex AST nodes in tag values are ignored (only simple JSON types preserved)
- Index files are per-project (not shared across workspaces)
- Requires `jason` dependency (added automatically)

## Testing

All functionality is thoroughly tested:
- Unit tests for collector, index management, and query logic
- Integration tests for Mix task
- Edge cases: deleted files, concurrent updates, malformed data

Run tests:
```bash
mix test
```

