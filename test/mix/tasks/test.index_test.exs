# Copyright 2025 remote.com. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

# FORK: test index - Tests for Test.Index task
defmodule Mix.Tasks.Test.IndexTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Test.Index

  @test_dir "test/mix/tasks/test_index_test_dir"

  defp test_index_dir do
    build_path = Mix.Project.build_path()
    build_base = Path.dirname(build_path)
    Path.join(build_base, "_test_index")
  end

  setup do
    File.rm_rf(@test_dir)
    File.mkdir_p!(@test_dir)

    # Clean up build path
    File.rm_rf(test_index_dir())

    # Set up config
    Styler.Config.set!(
      test_index_base_dir: @test_dir,
      test_index_enabled: true
    )

    on_exit(fn ->
      File.rm_rf(@test_dir)
      File.rm_rf(test_index_dir())
    end)

    :ok
  end

  describe "run/1" do
    test "outputs all test files when no filters provided" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "test1_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test something", "line" => 1, "tags" => []}]
          },
          "test2_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test another", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--list"])
        end)

      assert String.contains?(output, "test1_test.exs")
      assert String.contains?(output, "test2_test.exs")
    end

    test "filters by --only tag" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "slow_test.exs" => %{
            "module_tags" => [%{"name" => "slow"}],
            "tests" => [%{"name" => "test slow", "line" => 1, "tags" => []}]
          },
          "fast_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test fast", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "slow", "--list"])
        end)

      assert String.contains?(output, "slow_test.exs")
      refute String.contains?(output, "fast_test.exs")
    end

    test "filters by --only tag with value" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "async_test.exs" => %{
            "module_tags" => [%{"name" => "async", "value" => true}],
            "tests" => [%{"name" => "test async", "line" => 1, "tags" => []}]
          },
          "sync_test.exs" => %{
            "module_tags" => [%{"name" => "async", "value" => false}],
            "tests" => [%{"name" => "test sync", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "async:true", "--list"])
        end)

      assert String.contains?(output, "async_test.exs")
      # Check that sync_test.exs is not in the output by checking the full path
      refute String.contains?(output, Path.join(@test_dir, "sync_test.exs"))
    end

    test "filters by --exclude tag" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "slow_test.exs" => %{
            "module_tags" => [%{"name" => "slow"}],
            "tests" => [%{"name" => "test slow", "line" => 1, "tags" => []}]
          },
          "fast_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test fast", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--exclude", "slow", "--list"])
        end)

      refute String.contains?(output, "slow_test.exs")
      assert String.contains?(output, "fast_test.exs")
    end

    test "filters by --include tag" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "integration_test.exs" => %{
            "module_tags" => [%{"name" => "integration"}],
            "tests" => [%{"name" => "test integration", "line" => 1, "tags" => []}]
          },
          "unit_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test unit", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--include", "integration", "--list"])
        end)

      assert String.contains?(output, "integration_test.exs")
      assert String.contains?(output, "unit_test.exs")
    end

    test "filters by --name-pattern" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "user_test.exs" => %{
            "module_tags" => [],
            "tests" => [
              %{"name" => "test user creation", "line" => 1, "tags" => []},
              %{"name" => "test user deletion", "line" => 5, "tags" => []}
            ]
          },
          "order_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test order processing", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--name-pattern", "user", "--list"])
        end)

      assert String.contains?(output, "user_test.exs")
      refute String.contains?(output, "order_test.exs")
    end

    test "filters by --name-pattern alias -n" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "user_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test user creation", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["-n", "user", "--list"])
        end)

      assert String.contains?(output, "user_test.exs")
    end

    test "filters by file path" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "user_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test user", "line" => 1, "tags" => []}]
          },
          "order_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test order", "line" => 1, "tags" => []}]
          }
        }
      })

      test_file = Path.join(@test_dir, "user_test.exs")

      output =
        capture_io(fn ->
          Index.run([test_file, "--list"])
        end)

      assert String.contains?(output, "user_test.exs")
      refute String.contains?(output, "order_test.exs")
    end

    test "filters by directory path" do
      subdir = Path.join(@test_dir, "subdir")
      File.mkdir_p!(subdir)

      create_index_file(subdir, %{
        "version" => "1.0",
        "directory" => Path.expand(subdir),
        "files" => %{
          "sub_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test sub", "line" => 1, "tags" => []}]
          }
        }
      })

      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "root_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test root", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run([subdir, "--list"])
        end)

      assert String.contains?(output, "sub_test.exs")
      refute String.contains?(output, "root_test.exs")
    end

    test "combines multiple filters" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "slow_integration_test.exs" => %{
            "module_tags" => [%{"name" => "slow"}, %{"name" => "integration"}],
            "tests" => [%{"name" => "test slow integration", "line" => 1, "tags" => []}]
          },
          "fast_integration_test.exs" => %{
            "module_tags" => [%{"name" => "integration"}],
            "tests" => [%{"name" => "test fast integration", "line" => 1, "tags" => []}]
          },
          "slow_unit_test.exs" => %{
            "module_tags" => [%{"name" => "slow"}],
            "tests" => [%{"name" => "test slow unit", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "integration", "--exclude", "slow", "--list"])
        end)

      assert String.contains?(output, "fast_integration_test.exs")
      refute String.contains?(output, "slow_integration_test.exs")
      refute String.contains?(output, "slow_unit_test.exs")
    end

    test "handles test-level tags" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "mixed_test.exs" => %{
            "module_tags" => [],
            "tests" => [
              %{"name" => "test with tag", "line" => 1, "tags" => [%{"name" => "slow"}]},
              %{"name" => "test without tag", "line" => 5, "tags" => []}
            ]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "slow", "--list"])
        end)

      assert String.contains?(output, "mixed_test.exs")
    end

    test "handles describe-level tags" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "describe_test.exs" => %{
            "module_tags" => [],
            "tests" => [
              %{
                "name" => "test in describe",
                "line" => 5,
                "tags" => [%{"name" => "describe_tag"}]
              }
            ]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "describe_tag", "--list"])
        end)

      assert String.contains?(output, "describe_test.exs")
    end

    test "returns empty output when no matches" do
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--only", "nonexistent", "--list"])
        end)

      assert output == ""
    end

    test "handles missing index files gracefully" do
      # No index file created
      output =
        capture_io(fn ->
          Index.run(["--list"])
        end)

      assert output == ""
    end

    test "handles invalid JSON gracefully" do
      # Create a valid index file first, then corrupt it
      create_index_file(@test_dir, %{
        "version" => "1.0",
        "directory" => Path.expand(@test_dir),
        "files" => %{
          "test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test", "line" => 1, "tags" => []}]
          }
        }
      })

      # Find the index file and corrupt it
      index_files = Path.wildcard(Path.join(test_index_dir(), "**/*.json"))
      if index_files != [] do
        File.write!(hd(index_files), "invalid json")
      end

      output =
        capture_io(fn ->
          Index.run(["--list"])
        end)

      # Should skip invalid JSON and return empty
      assert output == ""
    end

    test "handles multiple directories" do
      subdir1 = Path.join(@test_dir, "dir1")
      subdir2 = Path.join(@test_dir, "dir2")
      File.mkdir_p!(subdir1)
      File.mkdir_p!(subdir2)

      create_index_file(subdir1, %{
        "version" => "1.0",
        "directory" => Path.expand(subdir1),
        "files" => %{
          "test1.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test 1", "line" => 1, "tags" => []}]
          }
        }
      })

      create_index_file(subdir2, %{
        "version" => "1.0",
        "directory" => Path.expand(subdir2),
        "files" => %{
          "test2.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test 2", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--list"])
        end)

      assert String.contains?(output, "test1.exs")
      assert String.contains?(output, "test2.exs")
    end

    test "filters by --doctest option" do
      create_index_file(@test_dir, %{
        "files" => %{
          "with_doctest_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test something", "line" => 1, "tags" => []}],
            "doctests" => ["SomeModule"]
          },
          "without_doctest_test.exs" => %{
            "module_tags" => [],
            "tests" => [%{"name" => "test another", "line" => 1, "tags" => []}]
          }
        }
      })

      output =
        capture_io(fn ->
          Index.run(["--doctest", "--list"])
        end)

      assert String.contains?(output, "with_doctest_test.exs")
      refute String.contains?(output, "without_doctest_test.exs")
    end
  end

  # FORK: test index - Updated to create per-file indexes in build path
  defp create_index_file(directory, data) do
    # Old format had "files" map, new format is per-file
    # Convert old format to new per-file format
    files = Map.get(data, "files", %{})

    Enum.each(files, fn {filename, file_data} ->
      test_file_path = Path.join(directory, filename)

      # Create the actual test file so it exists (required for new filtering logic)
      File.mkdir_p!(Path.dirname(test_file_path))
      File.write!(test_file_path, "# Test file\n")

      # Use base_dir from config
      base_dir = Styler.Config.get(:test_index_base_dir) || "test"
      index_file_path = Styler.TestIndex.index_file_path(test_file_path, test_index_base_dir: base_dir)

      # Create per-file index (using relative path)
      project_root = File.cwd!()
      relative_file_path = Path.relative_to(test_file_path, project_root)

      index_data = %{
        "version" => "1.0",
        "file" => relative_file_path
      }
      |> Map.merge(file_data)

      File.mkdir_p!(Path.dirname(index_file_path))
      File.write!(index_file_path, Jason.encode!(index_data, pretty: true))
    end)
  end
end
