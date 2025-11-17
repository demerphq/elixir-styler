# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Collects test metadata during AST traversal
defmodule Styler.Style.TestCollector do
  @moduledoc """
  Collects test tags and test names from ExUnit test files.

  This style module traverses the AST and collects:
  - Module-level tags (@moduletag)
  - Describe block tags (@describetag)
  - Test-level tags (@tag)
  - Test names and line numbers
  - Describe block hierarchy

  The collected information is stored in the context's :test_info key.
  """

  @behaviour Styler.Style

  # Handle doctest statements
  def run({{:doctest, _meta, args}, _} = zipper, ctx) when is_list(args) do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        # Extract the module name(s) from doctest args
        doctest_modules = extract_doctest_modules(args)
        updated_test_info = update_in(test_info.doctests, &(doctest_modules ++ &1))
        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Handle @moduletag
  def run({{:@, _meta, [{:moduletag, _meta2, args}]}, _} = zipper, ctx) when is_list(args) do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        tags = extract_tags(args)
        updated_test_info = update_in(test_info.module_tags, &(tags ++ &1))
        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Handle @describetag
  def run({{:@, _meta, [{:describetag, _meta2, args}]}, _} = zipper, ctx) do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        tags = extract_tags(args)

        updated_stack =
          case test_info.describe_stack do
            [current | rest] ->
              [Map.update!(current, :tags, fn existing -> tags ++ existing end) | rest]

            [] ->
              [%{tags: tags}]
          end

        updated_test_info = Map.put(test_info, :describe_stack, updated_stack)
        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Handle @tag (regular test tag)
  def run({{:@, _meta, [{:tag, _meta2, args}]}, _} = zipper, ctx) do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        tags = extract_tags(args)
        updated_test_info = Map.put(test_info, :pending_tags, tags)
        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Handle test definitions
  # Test can have 2 args: test "name" do ... end
  # Or 3 args: test "name", context do ... end
  def run({{:test, meta, args}, _} = zipper, ctx) when is_list(args) and length(args) >= 2 do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        [name | _rest] = args
        test_name = extract_string(name)

        # Combine all tag sources
        module_tags = test_info.module_tags || []
        describe_tags = Enum.flat_map(test_info.describe_stack || [], &Map.get(&1, :tags, []))
        test_tags = Map.get(test_info, :pending_tags, [])

        all_tags = module_tags ++ describe_tags ++ test_tags

        # Normalize tags to consistent format before storing
        normalized_tags = normalize_tags_for_json(all_tags)

        test_entry = %{
          name: test_name,
          line: meta[:line],
          tags: normalized_tags
        }

        updated_test_info =
          test_info
          |> update_in([:tests], fn tests -> [test_entry | tests || []] end)
          |> Map.delete(:pending_tags)

        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Handle describe blocks - push onto stack
  def run({{:describe, _meta, [name, _body]}, _} = zipper, ctx) do
    case Map.get(ctx, :test_info) do
      nil ->
        # Test indexing disabled, skip
        {:cont, zipper, ctx}

      test_info ->
        describe_name = extract_string(name)
        updated_stack = [%{name: describe_name, tags: []} | test_info.describe_stack || []]
        updated_test_info = Map.put(test_info, :describe_stack, updated_stack)
        ctx = Map.put(ctx, :test_info, updated_test_info)
        {:cont, zipper, ctx}
    end
  end

  # Default: continue traversal
  def run(zipper, ctx), do: {:cont, zipper, ctx}

  # Helper: Extract tags from AST
  # Args can be:
  # - [:slow] for @tag :slow (without token_metadata)
  # - [{:__block__, meta, [:slow]}] for @tag :slow (with token_metadata)
  # - [[timeout: 5000]] for @tag timeout: 5000 (keyword list wrapped in list)
  # - [[:slow, timeout: 5000]] for @tag [:slow, timeout: 5000]
  defp extract_tags([arg]) when is_atom(arg), do: [arg]

  # Handle AST node: {:__block__, meta, [value]}
  defp extract_tags([{:__block__, _meta, [value]}]) when is_atom(value), do: [value]

  defp extract_tags([{:__block__, _meta, [value]}]) when is_list(value) do
    # Handle {:__block__, meta, [[timeout: 5000]]} or {:__block__, meta, [:slow]}
    normalize_tag_list(value)
  end

  defp extract_tags([arg]) when is_list(arg) do
    # Check if it's a nested list like [[timeout: 5000]]
    # Keyword lists are lists of tuples, so we need to check if hd is a tuple
    if length(arg) == 1 and is_list(hd(arg)) and not is_atom(hd(arg)) and not is_tuple(hd(arg)) do
      # Handle case like [[timeout: 5000]] - unwrap the inner list
      normalize_tag_list(hd(arg))
    else
      # Handle case like [:slow] or [async: true] (keyword list)
      normalize_tag_list(arg)
    end
  end

  defp extract_tags(_), do: []

  # Normalize tag list (handles [:slow, timeout: 5000, async: true])
  # Handles both raw values and AST nodes from token_metadata: true
  # Only keeps simple tags - skips complex AST nodes
  defp normalize_tag_list(list) when is_list(list) do
    list
    |> Enum.map(fn
      # AST node for keyword tuple: {{:__block__, meta, [key]}, {:__block__, meta2, [value]}}
      {{:__block__, _meta, [key]}, {:__block__, _meta2, [value]}} when is_atom(key) ->
        case extract_simple_value(value) do
          {:ok, simple_value} -> {key, simple_value}
          :error -> nil
        end

      # AST node for keyword tuple: {key, {:__block__, meta, [value]}}
      {key, {:__block__, _meta, [value]}} when is_atom(key) ->
        case extract_simple_value(value) do
          {:ok, simple_value} -> {key, simple_value}
          :error -> nil
        end

      # AST node for keyword tuple: {{:__block__, meta, [key]}, value}
      {{:__block__, _meta, [key]}, value} when is_atom(key) ->
        case extract_simple_value(value) do
          {:ok, simple_value} -> {key, simple_value}
          :error -> nil
        end

      # AST node for keyword tuple: {key, value} where value might be AST
      {key, value} when is_atom(key) ->
        case extract_simple_value(value) do
          {:ok, simple_value} -> {key, simple_value}
          :error -> nil
        end

      # AST node for atom: {:__block__, meta, [atom]}
      {:__block__, _meta, [atom]} when is_atom(atom) ->
        atom

      # Raw atom
      atom when is_atom(atom) ->
        atom

      # Raw keyword tuple with simple value
      {key, value} when is_atom(key) ->
        case extract_simple_value(value) do
          {:ok, simple_value} -> {key, simple_value}
          :error -> nil
        end

      # Complex AST node - skip it
      _other ->
        nil
    end)
    |> Enum.reject(&is_nil/1)
  end

  # Extract simple value from AST node - only returns simple JSON-serializable values
  # Returns {:ok, value} for simple values, :error for complex AST nodes
  defp extract_simple_value({:__block__, _meta, [value]}) do
    extract_simple_value(value)
  end

  defp extract_simple_value(atom) when is_atom(atom), do: {:ok, atom}
  defp extract_simple_value(value) when is_binary(value), do: {:ok, value}
  defp extract_simple_value(value) when is_number(value), do: {:ok, value}
  defp extract_simple_value(value) when is_boolean(value), do: {:ok, value}

  defp extract_simple_value(value) when is_list(value) do
    # Only allow lists of simple values
    case Enum.reduce_while(value, [], fn item, acc ->
           case extract_simple_value(item) do
             {:ok, simple_item} -> {:cont, [simple_item | acc]}
             :error -> {:halt, :error}
           end
         end) do
      :error -> :error
      simple_list -> {:ok, Enum.reverse(simple_list)}
    end
  end

  # Complex AST nodes (tuples that aren't keyword tuples) - skip them
  defp extract_simple_value(value) when is_tuple(value) do
    # Check if it's a simple keyword tuple {key, value} with atom key
    case value do
      {key, val} when is_atom(key) ->
        case extract_simple_value(val) do
          {:ok, simple_val} -> {:ok, {key, simple_val}}
          :error -> :error
        end

      _ ->
        # Complex AST node - not a simple value
        :error
    end
  end

  # Maps and other complex structures - skip them
  defp extract_simple_value(_value), do: :error

  # Helper: Extract string from AST (handles string literals, sigils, etc.)
  defp extract_string({:__block__, _meta, [string]}) when is_binary(string), do: string
  defp extract_string({:sigil_s, _meta, [{:<<>>, _meta2, [string]}, _]}) when is_binary(string), do: string
  defp extract_string({:sigil_S, _meta, [{:<<>>, _meta2, [string]}, _]}) when is_binary(string), do: string
  defp extract_string(string) when is_binary(string), do: string
  defp extract_string(_), do: ""

  # Helper: Extract doctest module names from AST
  # doctest can be called with:
  # - doctest ModuleName
  # - doctest ModuleName, option: value
  # - doctest ModuleName, ModuleName2
  defp extract_doctest_modules([arg]) do
    case extract_doctest_module(arg) do
      nil -> []
      module -> [module]
    end
  end

  defp extract_doctest_modules([arg | rest]) when is_list(rest) do
    # Handle doctest ModuleName, option: value or doctest Module1, Module2
    # Check if rest is keyword list (options) or more modules
    if Keyword.keyword?(rest) do
      # It's options, only extract the first arg
      case extract_doctest_module(arg) do
        nil -> []
        module -> [module]
      end
    else
      # It's multiple modules
      [arg | rest]
      |> Enum.take_while(&(not Keyword.keyword?([&1])))
      |> Enum.map(&extract_doctest_module/1)
      |> Enum.reject(&is_nil/1)
    end
  end

  defp extract_doctest_modules(_), do: []

  # Extract a single module name from AST
  defp extract_doctest_module({:__aliases__, _meta, parts}) do
    # Convert __aliases__ to string like "Module.Name"
    parts
    |> Enum.map(fn
      {:__block__, _meta, [atom]} when is_atom(atom) -> Atom.to_string(atom)
      atom when is_atom(atom) -> Atom.to_string(atom)
      _ -> ""
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(".")
  end

  defp extract_doctest_module(atom) when is_atom(atom) do
    atom
    |> Atom.to_string()
    |> String.replace_leading("Elixir.", "")
  end

  defp extract_doctest_module({:__block__, _meta, [value]}) do
    extract_doctest_module(value)
  end

  defp extract_doctest_module(_), do: nil

  # Helper: Normalize tags for JSON serialization
  defp normalize_tags_for_json(tags) when is_list(tags) do
    Enum.map(tags, fn
      %{name: name, value: value} ->
        %{name: atom_to_string(name), value: normalize_json_value(value)}

      %{name: name} ->
        %{name: atom_to_string(name)}

      atom when is_atom(atom) ->
        %{name: atom_to_string(atom)}

      {key, value} when is_atom(key) ->
        %{name: atom_to_string(key), value: normalize_json_value(value)}

      other ->
        # Fallback for unexpected formats
        %{name: inspect(other)}
    end)
  end

  defp normalize_tags_for_json(_), do: []

  defp atom_to_string(atom) when is_atom(atom) do
    atom
    |> Atom.to_string()
    |> String.replace_leading("Elixir.", "")
  end

  defp normalize_json_value(atom) when is_atom(atom), do: atom_to_string(atom)
  defp normalize_json_value(value) when is_binary(value), do: value
  defp normalize_json_value(value) when is_number(value), do: value
  defp normalize_json_value(value) when is_boolean(value), do: value
  defp normalize_json_value(value) when is_list(value), do: Enum.map(value, &normalize_json_value/1)
  # At this point, all values should be simple JSON-serializable types
  # If we get something else, it's a bug - but we'll handle it gracefully
  defp normalize_json_value(value) when is_tuple(value) do
    # Should only be simple keyword tuples {key, value} at this point
    case value do
      {key, val} when is_atom(key) ->
        # This shouldn't happen if extract_simple_value worked correctly
        # But handle it just in case
        %{"key" => atom_to_string(key), "value" => normalize_json_value(val)}

      _ ->
        # Unexpected tuple - convert to string as fallback
        inspect(value, limit: :infinity)
    end
  end

  defp normalize_json_value(value) do
    # Fallback: should not happen for valid tags, but handle gracefully
    inspect(value, limit: :infinity)
  end
end
