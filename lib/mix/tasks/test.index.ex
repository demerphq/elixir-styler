# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Query task for test file selection
defmodule Mix.Tasks.Test.Index do
  @shortdoc "Runs tests using the test index, or lists matching test files with --list"
  @moduledoc """
  Queries the test index to determine which test files need to be compiled
  to run tests matching the given selection criteria.

  Supports the same test selection options as `mix test`:
  - File/directory paths
  - Line numbers (file_test.exs:12)
  - --only, --exclude, --include (tag filters)
  - --name-pattern (test name regex)
  - --doctest (select files that contain doctests)

  ## Running Tests

  By default, executes the filtered tests directly:

      $ mix test.index --only integration
      $ mix test.index --only slow --trace

  All test execution options are supported and passed through to the test runner.
  You can combine execution with `--summary` or `--detail` to see what will run first:

      $ mix test.index --only integration --summary

  ## File List Output

  Use `--list` to output file paths (one per line) instead of executing:

      $ mix test.index --only integration --list
      $ mix test --only integration $(mix test.index --only integration --list)

  ## Summary Report

  Use `--summary` to get a summary report of all test files:

      $ mix test.index --summary

  Shows for each file:
  - Number of tests
  - Whether it has doctests (and which modules)
  - Module tags count
  - Warning for empty files (0 tests)

  Use `--detail` to get a detailed report showing all test names and tags:

      $ mix test.index --detail

  Shows for each file:
  - Module tags (with values)
  - Doctest modules
  - Each test name with line number
  - Tags for each test (with values)

  Use `--empty` with `--summary` or `--detail` to show only files with 0 tests:

      $ mix test.index --summary --empty
      $ mix test.index --detail --empty
  """

  use Mix.Task

  @switches [
    # Selection options (used for filtering)
    only: :keep,
    exclude: :keep,
    include: :keep,
    name_pattern: :string,
    doctest: :boolean,

    # Index-specific options
    dry_run: :boolean,
    summary: :boolean,
    detail: :boolean,
    empty: :boolean,
    clean: :boolean,
    auto_clean: :boolean,
    list: :boolean,

    # Execution options (passed to test runner)
    all_warnings: :boolean,
    breakpoints: :boolean,
    force: :boolean,
    color: :boolean,
    cover: :boolean,
    export_coverage: :string,
    trace: :boolean,
    max_cases: :integer,
    max_failures: :integer,
    max_requires: :integer,
    seed: :integer,
    compile: :boolean,
    start: :boolean,
    timeout: :integer,
    raise: :boolean,
    deps_check: :boolean,
    archives_check: :boolean,
    elixir_version_check: :boolean,
    failed: :boolean,
    stale: :boolean,
    listen_on_stdin: :boolean,
    formatter: :keep,
    slowest: :integer,
    slowest_modules: :integer,
    partitions: :integer,
    preload_modules: :boolean,
    warnings_as_errors: :boolean,
    profile_require: :string,
    exit_status: :integer,
    repeat_until_failure: :integer,
    timing_file: :string,
    sample_pct: :integer
  ]

  @aliases [b: :breakpoints, n: :name_pattern]

  def run(args) do
    # Initialize config if not already set (needed when running as standalone task)
    Styler.Config.set([])

    {opts, files} = OptionParser.parse!(args, strict: @switches, aliases: @aliases)

    # Compile name pattern regex if provided
    opts =
      if opts[:name_pattern] do
        Keyword.put(opts, :name_pattern, Regex.compile!(opts[:name_pattern]))
      else
        opts
      end

    # Set default for auto_clean (true if not specified)
    opts = Keyword.put_new(opts, :auto_clean, true)

    # Load all index files (with cleanup if requested)
    index_data = load_all_indexes(opts)

    # Separate selection options from execution options
    {_selection_opts, execution_opts} = separate_options(opts)

    # Filter files based on selection criteria (use full opts to include --doctest)
    matching_files = filter_files(index_data, opts, files)

    # Extract just the file paths (keys of the map) and sort them
    file_paths =
      matching_files
      |> Map.keys()
      |> Enum.sort()

    # Handle report modes (summary/detail) - these can be combined with execution
    if opts[:detail] do
      show_detail(index_data, opts)
    end

    if opts[:summary] do
      show_summary(index_data, opts)
    end

    # Default behavior: execute tests unless --list is specified
    list? = Keyword.get(opts, :list, false)
    detail? = Keyword.get(opts, :detail, false)
    summary? = Keyword.get(opts, :summary, false)

    if list? do
      # Output file list when --list is specified
      project_root = File.cwd!()

      Enum.each(file_paths, fn path ->
        relative_path = Path.relative_to(path, project_root)
        Mix.shell().info(relative_path)
      end)
    end

    # Execute tests by default (unless --list is specified or showing report only)
    if not list? and not (detail? || summary?) do
      execute_tests(file_paths, execution_opts, args)
    end
  end

  defp filter_files(index_data, opts, files) do
    # FORK: test index - Use shared query module
    filtered = Styler.TestIndex.Query.filter_files(index_data, opts, files)

    # Apply --doctest filter if specified
    if Keyword.get(opts, :doctest, false) do
      Enum.filter(filtered, fn {_file, file_data} ->
        doctests = Map.get(file_data, "doctests", [])
        length(doctests) > 0
      end)
      |> Map.new()
    else
      filtered
    end
  end

  # Load all index files from build path
  # FORK: test index - Use shared query module
  defp load_all_indexes(opts) do
    Styler.TestIndex.Query.load_all_indexes(opts)
  end

  # Show summary report of all test files
  defp show_summary(index_data, opts) do
    # Filter to empty files if requested
    index_data =
      if opts[:empty] do
        index_data
        |> Enum.filter(fn {_file, file_data} ->
          tests = Map.get(file_data, "tests", [])
          length(tests) == 0
        end)
        |> Map.new()
      else
        index_data
      end

    # In summary mode, if auto_clean is false, filter out old dead files from display (but don't delete them)
    # If auto_clean is true (default), they're already deleted in load_all_indexes
    auto_clean = Keyword.get(opts, :auto_clean, true)
    index_data =
      if not auto_clean do
        # Filter out old dead files for display (but keep them in the index since auto_clean is false)
        Enum.filter(index_data, fn {file_path, file_data} ->
          if Map.get(file_data, "_missing", false) do
            # Find the index file to check its age
            index_file = find_index_file_for_path(file_path)
            if index_file do
              # Only show if not older than 30 days
              not index_file_old?(index_file)
            else
              true
            end
          else
            true
          end
        end)
        |> Map.new()
      else
        # auto_clean is true (default) - old dead files already deleted in load_all_indexes
        index_data
      end

    # Get project root for relative paths
    project_root = File.cwd!()

    # Sort by file path
    sorted_files =
      Enum.sort_by(index_data, fn {file_path, _data} -> file_path end)

    # Print header
    Mix.shell().info("Test File Summary")
    Mix.shell().info(String.duplicate("=", 80))
    Mix.shell().info("")

    # Print each file's summary
    Enum.each(sorted_files, fn {file_path, file_data} ->
      relative_path = Path.relative_to(file_path, project_root)
      print_file_summary(relative_path, file_data)
    end)

    # Count index files (now in build path)
    index_dir = test_index_dir()

    index_files =
      if File.exists?(index_dir) do
        Path.wildcard(Path.join(index_dir, "**/*.json"))
        |> Enum.filter(&File.exists?/1)
      else
        []
      end

    index_file_count = length(index_files)

    # Count test files
    test_file_count = map_size(index_data)

    total_tests =
      Enum.reduce(index_data, 0, fn {_file, file_data}, acc ->
        tests = Map.get(file_data, "tests", [])
        acc + length(tests)
      end)

    total_doctests =
      Enum.reduce(index_data, 0, fn {_file, file_data}, acc ->
        doctests = Map.get(file_data, "doctests", [])
        acc + length(doctests)
      end)

    Mix.shell().info("")
    Mix.shell().info(String.duplicate("=", 80))

    "Total: ~B index files, ~B test files, ~B tests, ~B doctests"
    |> :io_lib.format([index_file_count, test_file_count, total_tests, total_doctests])
    |> IO.chardata_to_string()
    |> Mix.shell().info()
  end

  # Find index file path for a given test file path
  defp find_index_file_for_path(file_path) do
    base_dir = Styler.Config.get(:test_index_base_dir) || "test"
    base_dir = Path.expand(base_dir)
    relative_path = Path.relative_to(file_path, base_dir)
    relative_index_path = String.replace_suffix(relative_path, ".exs", ".json")
    index_dir = test_index_dir()
    index_file = Path.join(index_dir, relative_index_path)

    if File.exists?(index_file) do
      index_file
    else
      nil
    end
  end

  # Check if index file is older than 30 days (for summary/detail modes)
  defp index_file_old?(index_file) do
    case File.stat(index_file) do
      {:ok, stat} ->
        index_mtime = stat.mtime
        now = :calendar.local_time()
        days_old = days_between(index_mtime, now)
        days_old > 30

      {:error, _} ->
        false
    end
  end

  # Calculate days between two timestamps
  defp days_between({{y1, m1, d1}, _time1}, {{y2, m2, d2}, _time2}) do
    # Convert to days since epoch (simplified calculation)
    days1 = :calendar.date_to_gregorian_days(y1, m1, d1)
    days2 = :calendar.date_to_gregorian_days(y2, m2, d2)
    days2 - days1
  end

  # Print summary for a single file
  defp print_file_summary(file_path, file_data) do
    tests = Map.get(file_data, "tests", [])
    doctests = Map.get(file_data, "doctests", [])
    module_tags = Map.get(file_data, "module_tags", [])
    is_missing = Map.get(file_data, "_missing", false)

    test_count = length(tests)
    doctest_count = length(doctests)
    module_tag_count = length(module_tags)

    # Print file path with missing indicator
    if is_missing do
      Mix.shell().info("#{file_path} [FILE MISSING]")
    else
      Mix.shell().info(file_path)
    end

    # Print test count
    "  Tests: ~B" |> :io_lib.format([test_count]) |> IO.chardata_to_string() |> Mix.shell().info()

    # Print doctests if present
    if doctest_count > 0 do
      doctest_modules = Enum.join(doctests, ", ")
      "  Doctests: ~s" |> :io_lib.format([doctest_modules]) |> IO.chardata_to_string() |> Mix.shell().info()
    end

    # Print module tags count if present
    if module_tag_count > 0 do
      "  Module tags: ~B" |> :io_lib.format([module_tag_count]) |> IO.chardata_to_string() |> Mix.shell().info()
    end

    Mix.shell().info("")
  end

  # Show detailed report of all test files with test names and tags
  defp show_detail(index_data, opts) do
    # Filter to empty files if requested
    index_data =
      if opts[:empty] do
        index_data
        |> Enum.filter(fn {_file, file_data} ->
          tests = Map.get(file_data, "tests", [])
          length(tests) == 0
        end)
        |> Map.new()
      else
        index_data
      end

    # In detail mode, if auto_clean is false, filter out old dead files from display
    auto_clean = Keyword.get(opts, :auto_clean, true)
    index_data =
      if not auto_clean do
        Enum.filter(index_data, fn {file_path, file_data} ->
          if Map.get(file_data, "_missing", false) do
            index_file = find_index_file_for_path(file_path)
            if index_file do
              not index_file_old?(index_file)
            else
              true
            end
          else
            true
          end
        end)
        |> Map.new()
      else
        index_data
      end

    # Get project root for relative paths
    project_root = File.cwd!()

    # Sort by file path
    sorted_files =
      Enum.sort_by(index_data, fn {file_path, _data} -> file_path end)

    # Print header
    Mix.shell().info("Test File Detail")
    Mix.shell().info(String.duplicate("=", 80))
    Mix.shell().info("")

    # Print each file's detailed information
    Enum.each(sorted_files, fn {file_path, file_data} ->
      relative_path = Path.relative_to(file_path, project_root)
      print_file_detail(relative_path, file_data)
    end)

    # Count index files
    index_dir = test_index_dir()
    index_files =
      if File.exists?(index_dir) do
        Path.wildcard(Path.join(index_dir, "**/*.json"))
        |> Enum.filter(&File.exists?/1)
      else
        []
      end

    index_file_count = length(index_files)
    test_file_count = map_size(index_data)

    total_tests =
      Enum.reduce(index_data, 0, fn {_file, file_data}, acc ->
        tests = Map.get(file_data, "tests", [])
        acc + length(tests)
      end)

    total_doctests =
      Enum.reduce(index_data, 0, fn {_file, file_data}, acc ->
        doctests = Map.get(file_data, "doctests", [])
        acc + length(doctests)
      end)

    Mix.shell().info("")
    Mix.shell().info(String.duplicate("=", 80))

    "Total: ~B index files, ~B test files, ~B tests, ~B doctests"
    |> :io_lib.format([index_file_count, test_file_count, total_tests, total_doctests])
    |> IO.chardata_to_string()
    |> Mix.shell().info()
  end

  # Print detailed information for a single file
  defp print_file_detail(file_path, file_data) do
    tests = Map.get(file_data, "tests", [])
    doctests = Map.get(file_data, "doctests", [])
    module_tags = Map.get(file_data, "module_tags", [])
    is_missing = Map.get(file_data, "_missing", false)

    # Print file path with missing indicator
    if is_missing do
      Mix.shell().info("#{file_path} [FILE MISSING]")
    else
      Mix.shell().info(file_path)
    end

    # Print module tags if present
    if module_tags != [] do
      tag_list = Enum.map(module_tags, fn tag ->
        case tag do
          %{"name" => name, "value" => value} -> "#{name}: #{inspect(value)}"
          %{"name" => name} -> name
          _ -> inspect(tag)
        end
      end)
      |> Enum.join(", ")

      "  Module tags: ~s" |> :io_lib.format([tag_list]) |> IO.chardata_to_string() |> Mix.shell().info()
    end

    # Print doctests if present
    if doctests != [] do
      doctest_list = Enum.join(doctests, ", ")
      "  Doctests: ~s" |> :io_lib.format([doctest_list]) |> IO.chardata_to_string() |> Mix.shell().info()
    end

    # Print each test with its details
    if tests != [] do
      Mix.shell().info("  Tests:")
      Enum.each(tests, fn test ->
        name = Map.get(test, "name", "")
        line = Map.get(test, "line")
        tags = Map.get(test, "tags", [])

        # Format test line
        test_line = if line do
          "    ~s (line ~B)" |> :io_lib.format([name, line]) |> IO.chardata_to_string()
        else
          "    ~s" |> :io_lib.format([name]) |> IO.chardata_to_string()
        end

        Mix.shell().info(test_line)

        # Print test tags if present
        if tags != [] do
          tag_list = Enum.map(tags, fn tag ->
            case tag do
              %{"name" => name, "value" => value} -> "#{name}: #{inspect(value)}"
              %{"name" => name} -> name
              _ -> inspect(tag)
            end
          end)
          |> Enum.join(", ")

          "      Tags: ~s" |> :io_lib.format([tag_list]) |> IO.chardata_to_string() |> Mix.shell().info()
        end
      end)
    else
      Mix.shell().info("  Tests: 0")
    end

    Mix.shell().info("")
  end

  # FORK: test index - Get test index directory path (independent of MIX_ENV)
  defp test_index_dir do
    # Get _build directory by going up from build_path
    build_path = Mix.Project.build_path()
    build_base = Path.dirname(build_path)
    Path.join(build_base, "_test_index")
  end

  # FORK: test index - Separate selection options from execution options
  @selection_options [:only, :exclude, :include, :name_pattern, :doctest]

  defp separate_options(opts) do
    selection_opts = Keyword.take(opts, @selection_options)
    execution_opts =
      Keyword.drop(
        opts,
        @selection_options ++ [:list, :dry_run, :summary, :detail, :empty, :clean, :auto_clean]
      )

    {selection_opts, execution_opts}
  end

  # FORK: test index - Execute tests with filtered files
  defp execute_tests(filtered_files, execution_opts, _original_args) do
    # Build args for test runner: execution options + filtered files
    runner_args = build_test_runner_args(filtered_files, execution_opts)

    # Use Mix.Task.run which handles parsing and works with any test runner
    Mix.Task.run("test", runner_args)
  end

  # FORK: test index - Build args list for test runner
  defp build_test_runner_args(filtered_files, execution_opts) do
    # Convert execution options back to CLI args
    execution_args = opts_to_args(execution_opts)

    # Add filtered file paths (convert from absolute to relative)
    # Index stores relative paths, but we use absolute paths as map keys
    # Convert back to relative for test runner
    project_root = File.cwd!()
    file_args = Enum.map(filtered_files, &Path.relative_to(&1, project_root))

    # Combine: execution options first, then files
    execution_args ++ file_args
  end

  # FORK: test index - Convert options back to CLI args
  defp opts_to_args(opts) do
    Enum.flat_map(opts, fn
      {key, true} when is_atom(key) ->
        ["--#{key}"]

      {key, values} when is_atom(key) and is_list(values) ->
        # Handle :keep options (multiple values like --only, --exclude, --include, --formatter)
        Enum.flat_map(values, fn value ->
          ["--#{key}", to_string(value)]
        end)

      {key, value} when is_atom(key) ->
        ["--#{key}", to_string(value)]

      _ ->
        []
    end)
  end
end
