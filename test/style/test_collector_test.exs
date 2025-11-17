# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Tests for TestCollector
defmodule Styler.Style.TestCollectorTest do
  use ExUnit.Case, async: true

  alias Styler.Style.TestCollector
  alias Styler.Zipper

  setup do
    Styler.Config.set!(test_index_enabled: true)
    :ok
  end

  describe "doctest" do
    test "collects doctest statements" do
      code = """
      defmodule MyTest do
        doctest MyModule
        doctest Other.Module

        test "something" do
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: [], doctests: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      assert length(final_context.test_info.doctests) == 2
      assert "MyModule" in final_context.test_info.doctests
      assert "Other.Module" in final_context.test_info.doctests
    end
  end

  describe "module tags" do
    test "collects @moduletag" do
      code = """
      defmodule MyTest do
        @moduletag :slow
        @moduletag async: true

        test "something" do
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      assert length(final_context.test_info.module_tags) == 2
      assert :slow in final_context.test_info.module_tags
      assert {:async, true} in final_context.test_info.module_tags
    end
  end

  describe "test tags" do
    test "collects @tag before test" do
      code = """
      defmodule MyTest do
        @tag :slow
        test "something" do
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      assert length(final_context.test_info.tests) == 1
      test = List.first(final_context.test_info.tests)
      assert test.name == "something"
      assert length(test.tags) == 1
      assert %{name: "slow"} in test.tags
    end

    test "collects @tag with value" do
      code = """
      defmodule MyTest do
        @tag timeout: 5000
        test "something" do
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      test = List.first(final_context.test_info.tests)
      assert %{name: "timeout", value: 5000} in test.tags
    end
  end

  describe "test names" do
    test "collects test name" do
      code = """
      defmodule MyTest do
        test "my test name" do
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      assert length(final_context.test_info.tests) == 1
      test = List.first(final_context.test_info.tests)
      assert test.name == "my test name"
    end
  end

  describe "describe blocks" do
    test "collects describe tags" do
      code = """
      defmodule MyTest do
        @describetag :integration

        describe "some group" do
          test "something" do
          end
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      test = List.first(final_context.test_info.tests)
      # Test should have describe tag
      assert %{name: "integration"} in test.tags
    end
  end

  describe "combined tags" do
    test "combines module, describe, and test tags" do
      code = """
      defmodule MyTest do
        @moduletag :slow

        @describetag :integration

        describe "group" do
          @tag timeout: 5000
          test "something" do
          end
        end
      end
      """

      {ast, _comments} = Styler.string_to_ast(code)
      zipper = Zipper.zip(ast)
      context = %{test_info: %{module_tags: [], tests: [], describe_stack: []}}

      {_zipper, final_context} = Zipper.traverse_while(zipper, context, &TestCollector.run/2)

      test = List.first(final_context.test_info.tests)
      tag_names = Enum.map(test.tags, & &1.name)
      assert "slow" in tag_names
      assert "integration" in tag_names
      assert "timeout" in tag_names
    end
  end
end
