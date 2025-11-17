# Copyright 2024 Adobe. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Styler do
  @moduledoc """
  Styler is a formatter plugin with stronger opinions on code organization, multi-line defs and other code-style matters.
  """

  alias Mix.Tasks.Format
  alias Styler.StyleError
  alias Styler.Zipper

  @behaviour Mix.Tasks.Format

  @styles [
    Styler.Style.ModuleDirectives,
    Styler.Style.Pipes,
    Styler.Style.Deprecations,
    Styler.Style.SingleNode,
    Styler.Style.Defs,
    Styler.Style.Blocks,
    Styler.Style.Configs,
    Styler.Style.CommentDirectives,
    # FORK: test index - collect test metadata
    Styler.Style.TestCollector
  ]

  @doc false
  def style({ast, comments}, file, opts) do
    on_error = opts[:on_error] || :log
    Styler.Config.set(opts)
    zipper = Zipper.zip(ast)

    # FORK: test index - initialize test_info in context
    initial_context = %{comments: comments, file: file}

    initial_context =
      if Styler.Config.get(:test_index_enabled) do
        Map.put(initial_context, :test_info, %{module_tags: [], tests: [], describe_stack: [], doctests: []})
      else
        initial_context
      end

    {{ast, _}, final_context} =
      Enum.reduce(@styles, {zipper, initial_context}, fn style, {zipper, context} ->
        try do
          {zipper, context} = Zipper.traverse_while(zipper, context, &style.run/2)
          {zipper, context}
        rescue
          exception ->
            exception = StyleError.exception(exception: exception, style: style, file: file)

            if on_error == :log do
              error = Exception.format(:error, exception, __STACKTRACE__)
              Mix.shell().error("#{error}\n#{IO.ANSI.reset()}Skipping style and continuing on")
              {zipper, context}
            else
              reraise exception, __STACKTRACE__
            end
        end
      end)

    comments = final_context.comments
    # FORK: test index - extract test_info from context
    test_info = Map.get(final_context, :test_info)

    # FORK: test index - return test_info as third element (or nil if disabled)
    {ast, comments, test_info}
  end

  @impl Format
  def features(_opts), do: [sigils: [], extensions: [".ex", ".exs"]]

  @impl Format
  def format(input, formatter_opts \\ []) do
    file = formatter_opts[:file]
    styler_opts = formatter_opts[:styler] || []

    {ast, comments, test_info} =
      input
      |> string_to_ast(to_string(file))
      |> style(file, styler_opts)

    # FORK: test index - update index if enabled and this is a test file
    if Styler.Config.get(:test_index_enabled) && test_file?(file) do
      # Update per-file index (with mtime check)
      Styler.TestIndex.update(file, test_info, styler_opts)
    end

    ast_to_string(ast, comments, formatter_opts)
  end

  # FORK: test index - helper to check if file is a test file
  defp test_file?(file) do
    file_str = to_string(file)
    String.contains?(file_str, "test/") and String.ends_with?(file_str, "_test.exs")
  end

  @doc false
  # Wrap `Code.string_to_quoted_with_comments` with our desired options
  def string_to_ast(code, file \\ "nofile") when is_binary(code) do
    Code.string_to_quoted_with_comments!(code,
      literal_encoder: &__MODULE__.literal_encoder/2,
      token_metadata: true,
      unescape: false,
      file: file
    )
  end

  @doc false
  def literal_encoder(literal, meta), do: {:ok, {:__block__, meta, [literal]}}

  @doc "Turns an ast and comments back into code, formatting it along the way."
  def ast_to_string(ast, comments \\ [], formatter_opts \\ []) do
    opts = [{:comments, comments}, {:escape, false} | formatter_opts]
    {line_length, opts} = Keyword.pop(opts, :line_length, 122)

    formatted =
      ast
      |> Code.quoted_to_algebra(opts)
      |> Inspect.Algebra.format(line_length)

    IO.iodata_to_binary([formatted, ?\n])
  end
end
