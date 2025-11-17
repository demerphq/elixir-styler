# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Manages per-file test index files
defmodule Styler.TestIndex do
  @moduledoc """
  Manages per-file test index files.

  Each test file has its own index file stored in the build path:
  `test/tiger/foo_test.exs` -> `_build/test/test_index/tiger/foo_test.json`
  that stores test metadata (tags, names, line numbers, doctests) for that file.
  """

  # FORK: test index - Environment variable to enable diagnostic output
  @debug_env_var "STYLER_TEST_INDEX_DEBUG"

  # FORK: test index - Environment variable to force index updates
  @force_update_env_var "STYLER_FORCE_TEST_INDEX_UPDATE"

  @doc """
  Get the index file path for a given test file.
  `test/tiger/foo_test.exs` -> `_build/_test_index/tiger/foo_test.json`
  """
  def index_file_path(test_file_path, opts \\ []) do
    test_file_path = Path.expand(test_file_path)
    base_dir = opts[:test_index_base_dir] || Styler.Config.get(:test_index_base_dir) || "test"
    base_dir = Path.expand(base_dir)

    # Get relative path from base_dir
    relative_path = Path.relative_to(test_file_path, base_dir)

    # Build index path in build directory (independent of MIX_ENV)
    # test/tiger/foo_test.exs -> _build/_test_index/tiger/foo_test.json
    index_dir = test_index_dir()

    # Replace .exs with .json
    relative_index_path = String.replace_suffix(relative_path, ".exs", ".json")

    Path.join(index_dir, relative_index_path)
  end

  # FORK: test index - Get test index directory path (independent of MIX_ENV)
  defp test_index_dir do
    # Get _build directory by going up from build_path
    build_path = Mix.Project.build_path()
    build_base = Path.dirname(build_path)
    Path.join(build_base, "_test_index")
  end

  @doc """
  Check if diagnostic output is enabled via environment variable.
  """
  def debug? do
    case System.get_env(@debug_env_var) do
      "1" -> true
      "true" -> true
      "TRUE" -> true
      _ -> false
    end
  end

  # FORK: test index - Output diagnostic message if debug is enabled
  @doc false
  def debug(message, args \\ []) do
    if debug?() do
      formatted = message |> :io_lib.format(args) |> IO.chardata_to_string()
      IO.puts(:stderr, "[test_index] " <> formatted)
    end
  end

  # FORK: test index - Get relative path from project root
  @doc false
  def relative_path(path) do
    case File.cwd() do
      {:ok, cwd} ->
        Path.relative_to(path, cwd)

      _ ->
        path
    end
  end

  @doc """
  Check if force update is enabled via environment variable.
  """
  def force_update? do
    case System.get_env(@force_update_env_var) do
      "1" -> true
      "true" -> true
      "TRUE" -> true
      _ -> false
    end
  end

  @doc """
  Check if index needs updating by comparing file mtime with index mtime.
  Returns true if index doesn't exist, file is newer, or force update is enabled.
  """
  def needs_update?(test_file_path, index_file_path) do
    if force_update?() do
      true
    else
      case File.stat(index_file_path) do
        {:ok, index_stat} ->
          case File.stat(test_file_path) do
            {:ok, file_stat} ->
              # Compare mtime tuples: {{year, month, day}, {hour, min, sec}}
              compare_mtime(file_stat.mtime, index_stat.mtime) == :gt

            {:error, _} ->
              true  # File doesn't exist? Update anyway
          end

        {:error, :enoent} ->
          true  # Index doesn't exist, need to create it

        {:error, _} ->
          true  # Error reading index, update to be safe
      end
    end
  end

  defp compare_mtime({{y1, m1, d1}, {h1, min1, s1}}, {{y2, m2, d2}, {h2, min2, s2}}) do
    cond do
      y1 > y2 -> :gt
      y1 < y2 -> :lt
      m1 > m2 -> :gt
      m1 < m2 -> :lt
      d1 > d2 -> :gt
      d1 < d2 -> :lt
      h1 > h2 -> :gt
      h1 < h2 -> :lt
      min1 > min2 -> :gt
      min1 < min2 -> :lt
      s1 > s2 -> :gt
      s1 < s2 -> :lt
      true -> :eq
    end
  end

  @doc """
  Read existing index for a test file.
  Returns nil if file doesn't exist or can't be parsed.
  """
  def read(index_file_path) do
    case File.read(index_file_path) do
      {:ok, content} ->
        case Jason.decode(content) do
          {:ok, data} -> data
          {:error, _} -> nil
        end

      {:error, _} ->
        nil
    end
  end

  @doc """
  Update index with new test info for a file.
  Uses mtime check to skip updates if file hasn't changed.
  Uses write-and-rename for atomic writes.
  """
  def update(test_file_path, test_info, opts \\ []) do
    # Merge opts with config to ensure base_dir is available
    merged_opts = Keyword.merge(opts, test_index_base_dir: Styler.Config.get(:test_index_base_dir))
    index_file_path = index_file_path(test_file_path, merged_opts)

    debug("Checking ~s", [relative_path(test_file_path)])

    # Check if update is needed
    if needs_update?(test_file_path, index_file_path) do
      # Build index data from test_info
      index_data = build_index_data(test_file_path, test_info)

      # Write atomically using write-and-rename
      write_atomic(index_file_path, index_data)

      test_count = length(Map.get(test_info, :tests, []))
      module_tag_count = length(Map.get(test_info, :module_tags, []))
      doctest_count = length(Map.get(test_info, :doctests, []))
      debug("~s: ~B tests, ~B module tags, ~B doctests", [
        Path.basename(test_file_path),
        test_count,
        module_tag_count,
        doctest_count
      ])
    else
      debug("Index up to date: ~s", [relative_path(index_file_path)])
    end

    :ok
  end

  defp build_index_data(test_file_path, test_info) do
    module_tags = normalize_tags_for_json(Map.get(test_info, :module_tags, []))
    tests = extract_tests(test_info)
    doctests = normalize_doctests(Map.get(test_info, :doctests, []))

    # Store relative path instead of absolute (for portability)
    project_root = File.cwd!()
    relative_file_path = Path.relative_to(test_file_path, project_root)

    # Build index data, only including keys that have data
    index_data = %{
      "version" => "1.0",
      "file" => relative_file_path,
      "tests" => tests
    }

    index_data = if module_tags != [], do: Map.put(index_data, "module_tags", module_tags), else: index_data
    index_data = if doctests != [], do: Map.put(index_data, "doctests", doctests), else: index_data

    index_data
  end

  defp extract_tests(test_info) do
    tests = Map.get(test_info, :tests, [])

    tests
    |> Enum.map(fn test ->
      tags = Map.get(test, :tags, [])

      # Only include tags if it has data
      test_data = %{
        "name" => Map.get(test, :name, ""),
        "line" => Map.get(test, :line)
      }

      if tags == [] do
        test_data
      else
        Map.put(test_data, "tags", normalize_tags_for_json(tags))
      end
    end)
    |> Enum.sort_by(& &1["line"] || 0)
  end

  defp normalize_tags_for_json(tags) when is_list(tags) do
    Enum.map(tags, fn tag ->
      case tag do
        %{name: name, value: value} ->
          tag_data = %{"name" => atom_to_string(name)}
          if value != nil do
            Map.put(tag_data, "value", normalize_json_value(value))
          else
            tag_data
          end

        atom when is_atom(atom) ->
          %{"name" => atom_to_string(atom)}

        _ ->
          %{"name" => inspect(tag)}
      end
    end)
  end

  defp normalize_tags_for_json(_), do: []

  defp normalize_doctests(doctests) when is_list(doctests) do
    Enum.map(doctests, fn
      atom when is_atom(atom) ->
        atom
        |> Atom.to_string()
        |> String.replace_leading("Elixir.", "")

      string when is_binary(string) ->
        string

      other ->
        inspect(other)
    end)
  end

  defp normalize_doctests(_), do: []

  defp normalize_json_value(value) when is_atom(value) do
    atom_to_string(value)
  end

  defp normalize_json_value(value) when is_binary(value) do
    value
  end

  defp normalize_json_value(value) when is_number(value) do
    value
  end

  defp normalize_json_value(value) when is_boolean(value) do
    value
  end

  defp normalize_json_value(value) when is_list(value) do
    Enum.map(value, fn
      {k, v} when is_atom(k) -> {atom_to_string(k), normalize_json_value(v)}
      {k, v} -> {k, normalize_json_value(v)}
      item -> normalize_json_value(item)
    end)
  end

  defp normalize_json_value(value) do
    # For complex AST nodes, convert to string representation
    inspect(value, limit: :infinity)
  end

  defp atom_to_string(atom) when is_atom(atom) do
    atom
    |> Atom.to_string()
    |> String.replace_leading("Elixir.", "")
  end

  defp atom_to_string(string) when is_binary(string), do: string

  @doc """
  Write index to file atomically using write-and-rename strategy.
  Writes to a temp file first, then renames it to the final location.
  """
  def write_atomic(index_file_path, index_data) do
    # Ensure directory exists
    index_file_path
    |> Path.dirname()
    |> File.mkdir_p!()

    # Write to temp file first
    temp_file_path = index_file_path <> ".tmp"
    json = Jason.encode!(index_data, pretty: true)
    File.write!(temp_file_path, json)

    # Atomic rename
    File.rename!(temp_file_path, index_file_path)

    debug("Wrote index: ~s", [relative_path(index_file_path)])
  end

  # Legacy functions for backwards compatibility (no-op now)
  @doc false
  def flush, do: :ok

  @doc false
  def flush_directory(_directory_path), do: :ok

  @doc false
  def shutdown, do: :ok
end
