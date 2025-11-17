# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Shared query logic for test index filtering
defmodule Styler.TestIndex.Query do
  @moduledoc """
  Shared query functions for filtering test index data.

  This module provides the core filtering logic used by both
  `Mix.Tasks.Test.Index` and `Mix.Tasks.Testy` to query the test index.
  """

  @doc """
  Load all index files from the build path.

  Returns a map of file_path => file_data.

  Options:
  - `:clean` - if true, immediately delete dead index files
  - `:auto_clean` - if true (default), delete dead index files older than 30 days
  """
  def load_all_indexes(opts \\ []) do
    index_dir = test_index_dir()
    clean = Keyword.get(opts, :clean, false)
    auto_clean = Keyword.get(opts, :auto_clean, true)

    # Find all .json files in test_index directory and subdirectories
    index_files =
      if File.exists?(index_dir) do
        Path.wildcard(Path.join(index_dir, "**/*.json"))
        |> Enum.filter(&File.exists?/1)
      else
        []
      end

    project_root = File.cwd!()

    Enum.reduce(index_files, %{}, fn index_file, acc ->
      case File.read(index_file) do
        {:ok, content} ->
          case Jason.decode(content) do
            {:ok, %{"file" => relative_file_path} = file_data} ->
              # Resolve relative path to absolute
              absolute_file_path = Path.expand(relative_file_path, project_root)

              # Check if the indexed file exists
              if File.exists?(absolute_file_path) do
                # File exists, include it (use absolute path as key for consistency)
                Map.put(acc, absolute_file_path, file_data)
              else
                # File doesn't exist - check if we should delete the index
                should_delete = clean || (auto_clean && index_file_old?(index_file))

                if should_delete do
                  File.rm(index_file)
                  acc
                else
                  # Keep in index but mark as missing (for summary mode)
                  Map.put(acc, absolute_file_path, Map.put(file_data, "_missing", true))
                end
              end

            {:error, _} ->
              acc
          end

        # Skip invalid JSON or missing files
        {:error, _} ->
          acc
      end
    end)
  end

  @doc """
  Filter index data based on file/directory paths.

  Handles both exact file matches and directory matches.
  """
  def filter_by_paths(index_data, files) do
    if files == [] do
      index_data
    else
      # Parse paths (handles line numbers: file_test.exs:12)
      {test_files, _line_filters} = ExUnit.Filters.parse_paths(files)

      filtered =
        Enum.filter(index_data, fn {file_path, _data} ->
          expanded_file = Path.expand(file_path)

          Enum.any?(test_files, fn test_file ->
            expanded_test = Path.expand(test_file)
            # Check if file matches exactly or is in directory
            expanded_file == expanded_test or
              String.starts_with?(expanded_file, expanded_test <> "/")
          end)
        end)

      Map.new(filtered)
    end
  end

  @doc """
  Filter index data based on tags (--only, --exclude, --include).

  Requires `all_index_data` for --include to work correctly.
  """
  def filter_by_tags(index_data, opts, all_index_data) do
    # Use ExUnit.Filters.parse to match mix test behavior
    only_filters =
      if Keyword.has_key?(opts, :only) do
        ExUnit.Filters.parse(Keyword.get_values(opts, :only))
      else
        []
      end

    exclude_filters =
      if Keyword.has_key?(opts, :exclude) do
        ExUnit.Filters.parse(Keyword.get_values(opts, :exclude))
      else
        []
      end

    include_filters =
      if Keyword.has_key?(opts, :include) do
        ExUnit.Filters.parse(Keyword.get_values(opts, :include))
      else
        []
      end

    # Apply --only: exclude all, then include matching
    index_data =
      if only_filters == [] do
        index_data
      else
        filtered =
          Enum.filter(index_data, fn {_file, file_data} ->
            matches_any_filter?(file_data, only_filters)
          end)

        Map.new(filtered)
      end

    # Apply --exclude
    index_data =
      if exclude_filters == [] do
        index_data
      else
        filtered =
          Enum.reject(index_data, fn {_file, file_data} ->
            matches_any_filter?(file_data, exclude_filters)
          end)

        Map.new(filtered)
      end

    # Apply --include (only meaningful if tests were excluded)
    if include_filters == [] do
      index_data
    else
      included_files =
        all_index_data
        |> Enum.filter(fn {_file, file_data} ->
          matches_any_filter?(file_data, include_filters)
        end)
        |> MapSet.new(&elem(&1, 0))

      current_files = MapSet.new(index_data, &elem(&1, 0))
      included_set = MapSet.union(current_files, included_files)

      included_list =
        Enum.filter(index_data, fn {file, _data} ->
          MapSet.member?(included_set, file)
        end) ++
          Enum.filter(all_index_data, fn {file, _data} ->
            MapSet.member?(included_set, file) and not Map.has_key?(index_data, file)
          end)

      Map.new(included_list)
    end
  end

  @doc """
  Filter index data based on test name pattern (regex).
  """
  def filter_by_name_pattern(index_data, nil), do: index_data

  def filter_by_name_pattern(index_data, regex) do
    filtered =
      Enum.filter(index_data, fn {_file, file_data} ->
        tests = Map.get(file_data, "tests", [])

        Enum.any?(tests, fn test ->
          Regex.match?(regex, test["name"] || "")
        end)
      end)

    Map.new(filtered)
  end

  @doc """
  Filter out files that don't exist (for query mode).
  """
  def filter_existing_files(index_data) do
    Enum.filter(index_data, fn {file_path, file_data} ->
      File.exists?(file_path) && !Map.get(file_data, "_missing", false)
    end)
    |> Map.new()
  end

  @doc """
  Main filtering function that applies all filters in the correct order.

  This is the main entry point for filtering index data.
  """
  def filter_files(index_data, opts, files) do
    index_data
    |> filter_existing_files()
    |> filter_by_paths(files)
    |> filter_by_tags(opts, index_data)
    |> filter_by_name_pattern(opts[:name_pattern])
  end

  # Check if file data matches any filter
  # ExUnit.Filters.parse returns a flat list: [:slow] or [async: "true"]
  defp matches_any_filter?(file_data, filters) do
    module_tags = Map.get(file_data, "module_tags", [])
    tests = Map.get(file_data, "tests", [])

    # Check if any test in the file matches any filter
    Enum.any?(tests, fn test ->
      all_tags = (test["tags"] || []) ++ module_tags

      # filters is a flat list like [:slow] or [async: "true"]
      Enum.any?(filters, fn filter_item ->
        matches_filter_item?(all_tags, filter_item)
      end)
    end)
  end

  # Check if tags match a single filter item
  # Filter items can be:
  # - Atoms: :slow
  # - Keyword tuples: {:async, "true"}
  defp matches_filter_item?(tags, filter_item) when is_atom(filter_item) do
    # Simple atom filter (e.g., :slow)
    tag_name = normalize_tag_name(filter_item)
    Enum.any?(tags, &(&1["name"] == tag_name))
  end

  defp matches_filter_item?(tags, {name, value}) when is_atom(name) do
    # Keyword tuple like {:async, "true"}
    tag_name = normalize_tag_name(name)

    # If value is nil or :ok, match any value
    if value == nil or value == :ok do
      Enum.any?(tags, &(&1["name"] == tag_name))
    else
      # Match specific value - handle string "true" -> boolean true
      normalized_value = normalize_value(value)

      Enum.any?(tags, fn tag ->
        tag["name"] == tag_name && Map.get(tag, "value") == normalized_value
      end)
    end
  end

  defp matches_filter_item?(_tags, _filter_item), do: false

  # Normalize tag names (atoms to strings, handle :Elixir. prefix)
  defp normalize_tag_name(atom) when is_atom(atom) do
    atom
    |> Atom.to_string()
    |> String.replace_leading("Elixir.", "")
  end

  defp normalize_tag_name(string) when is_binary(string), do: string

  # Normalize filter values for comparison
  # ExUnit.Filters.parse converts "true" to string "true", but JSON has boolean true
  defp normalize_value("true"), do: true
  defp normalize_value("false"), do: false

  defp normalize_value(atom) when is_atom(atom) do
    # Keep boolean atoms as atoms, convert others to strings
    case atom do
      true -> true
      false -> false
      _ -> atom_to_string(atom)
    end
  end

  defp normalize_value(value) when is_binary(value), do: value
  defp normalize_value(value) when is_number(value), do: value
  defp normalize_value(value) when is_boolean(value), do: value
  defp normalize_value(value), do: value

  defp atom_to_string(atom) when is_atom(atom) do
    atom
    |> Atom.to_string()
    |> String.replace_leading("Elixir.", "")
  end

  # Check if index file is older than 30 days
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

  # Get test index directory path (independent of MIX_ENV)
  defp test_index_dir do
    # Get _build directory by going up from build_path
    build_path = Mix.Project.build_path()
    build_base = Path.dirname(build_path)
    Path.join(build_base, "_test_index")
  end
end
