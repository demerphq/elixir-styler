# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Tests for TestIndex
defmodule Styler.TestIndexTest do
  use ExUnit.Case, async: false

  @test_dir "test/styler/test_index_test_dir"
  @test_file Path.join(@test_dir, "my_test.exs")

  defp test_index_dir do
    build_path = Mix.Project.build_path()
    build_base = Path.dirname(build_path)
    Path.join(build_base, "_test_index")
  end

  defp index_file do
    test_index_dir()
    |> Path.join("styler")
    |> Path.join("test_index_test_dir")
    |> Path.join("my_test.json")
  end

  setup do
    # Clean up before each test
    File.rm_rf(@test_dir)
    File.mkdir_p!(@test_dir)

    # Clean up build path
    File.rm_rf(test_index_dir())

    Styler.Config.set!(test_index_enabled: true, test_index_base_dir: "test")

    on_exit(fn ->
      File.rm_rf(@test_dir)
      File.rm_rf(test_index_dir())
    end)

    :ok
  end

  describe "index_file_path/2" do
    test "returns path in build directory with parallel tree structure" do
      index_path = Styler.TestIndex.index_file_path(@test_file, test_index_base_dir: "test")

      assert Path.expand(index_path) == Path.expand(index_file())
    end
  end

  describe "needs_update?/2" do
    test "returns true if index doesn't exist" do
      File.write!(@test_file, "")

      assert Styler.TestIndex.needs_update?(@test_file, index_file()) == true
    end

    test "returns true if test file is newer than index" do
      File.write!(@test_file, "")
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), "{}")

      # Touch test file to make it newer
      :timer.sleep(1100)  # Ensure at least 1 second difference
      File.touch!(@test_file)

      assert Styler.TestIndex.needs_update?(@test_file, index_file()) == true
    end

    test "returns false if index is newer than test file" do
      File.write!(@test_file, "")
      :timer.sleep(1100)
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), "{}")
      File.touch!(index_file())

      assert Styler.TestIndex.needs_update?(@test_file, index_file()) == false
    end

    test "returns true if force update env var is set" do
      File.write!(@test_file, "")
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), "{}")
      File.touch!(index_file())

      System.put_env("STYLER_FORCE_TEST_INDEX_UPDATE", "1")
      try do
        assert Styler.TestIndex.needs_update?(@test_file, index_file()) == true
      after
        System.delete_env("STYLER_FORCE_TEST_INDEX_UPDATE")
      end
    end
  end

  describe "update/3" do
    test "creates new index file with test info" do
      File.write!(@test_file, "")

      test_info = %{
        module_tags: [:slow],
        tests: [
          %{name: "test something", line: 5, tags: [%{name: "slow"}]}
        ]
      }

      Styler.TestIndex.update(@test_file, test_info)

      assert File.exists?(index_file())

      index_data = Jason.decode!(File.read!(index_file()))
      assert index_data["version"] == "1.0"
      # Index now stores relative paths
      project_root = File.cwd!()
      assert index_data["file"] == Path.relative_to(@test_file, project_root)
      assert length(index_data["tests"]) == 1
      assert hd(index_data["tests"])["name"] == "test something"
      assert index_data["module_tags"] == [%{"name" => "slow"}]
    end

    test "updates existing index file when file is newer" do
      File.write!(@test_file, "")

      # Create old index
      old_data = %{
        "version" => "1.0",
        "file" => Path.expand(@test_file),
        "tests" => [%{"name" => "old test", "line" => 1}]
      }
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), Jason.encode!(old_data))

      # Make test file newer
      :timer.sleep(1100)
      File.touch!(@test_file)

      # Update with new test info
      test_info = %{
        module_tags: [:slow],
        tests: [
          %{name: "new test", line: 5, tags: [%{name: "slow"}]}
        ]
      }

      Styler.TestIndex.update(@test_file, test_info)

      index_data = Jason.decode!(File.read!(index_file()))
      assert length(index_data["tests"]) == 1
      assert hd(index_data["tests"])["name"] == "new test"
    end

    test "skips update if index is newer than test file" do
      File.write!(@test_file, "")

      # Create index
      initial_data = %{
        "version" => "1.0",
        "file" => Path.expand(@test_file),
        "tests" => [%{"name" => "test something", "line" => 5}]
      }
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), Jason.encode!(initial_data))

      # Make index newer
      :timer.sleep(1100)
      File.touch!(index_file())

      # Try to update with same data
      test_info = %{
        module_tags: [],
        tests: [
          %{name: "test something", line: 5, tags: []}
        ]
      }

      Styler.TestIndex.update(@test_file, test_info)

      # Should not have updated (index is newer)
      index_data = Jason.decode!(File.read!(index_file()))
      assert length(index_data["tests"]) == 1
      assert hd(index_data["tests"])["name"] == "test something"
    end

    test "omits empty arrays from JSON" do
      File.write!(@test_file, "")

      test_info = %{
        module_tags: [],
        tests: [
          %{name: "test something", line: 5, tags: []}
        ],
        doctests: []
      }

      Styler.TestIndex.update(@test_file, test_info)

      index_data = Jason.decode!(File.read!(index_file()))
      refute Map.has_key?(index_data, "module_tags")
      refute Map.has_key?(index_data, "doctests")
      assert Map.has_key?(index_data, "tests")
    end

    test "sorts tests by line number" do
      File.write!(@test_file, "")

      test_info = %{
        module_tags: [],
        tests: [
          %{name: "test third", line: 30, tags: []},
          %{name: "test first", line: 10, tags: []},
          %{name: "test second", line: 20, tags: []}
        ]
      }

      Styler.TestIndex.update(@test_file, test_info)

      index_data = Jason.decode!(File.read!(index_file()))
      tests = index_data["tests"]

      assert length(tests) == 3
      assert Enum.at(tests, 0)["line"] == 10
      assert Enum.at(tests, 0)["name"] == "test first"
      assert Enum.at(tests, 1)["line"] == 20
      assert Enum.at(tests, 1)["name"] == "test second"
      assert Enum.at(tests, 2)["line"] == 30
      assert Enum.at(tests, 2)["name"] == "test third"
    end
  end

  describe "read/1" do
    test "reads and parses existing index" do
      data = %{"version" => "1.0", "file" => @test_file, "tests" => []}
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), Jason.encode!(data))

      assert Styler.TestIndex.read(index_file()) == data
    end

    test "returns nil if file doesn't exist" do
      assert Styler.TestIndex.read(index_file()) == nil
    end

    test "returns nil if file is invalid JSON" do
      File.mkdir_p!(Path.dirname(index_file()))
      File.write!(index_file(), "invalid json")

      assert Styler.TestIndex.read(index_file()) == nil
    end
  end

  describe "write_atomic/2" do
    test "writes index data atomically using write-and-rename" do
      data = %{"version" => "1.0", "file" => @test_file, "tests" => []}
      Styler.TestIndex.write_atomic(index_file(), data)

      assert File.exists?(index_file())
      refute File.exists?(index_file() <> ".tmp")  # Temp file should be gone
      content = File.read!(index_file())
      assert content =~ "version"
      assert content =~ "1.0"
    end
  end
end
