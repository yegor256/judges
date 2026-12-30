# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

Feature: Import
  I want to import YAML into a factbase

  Scenario: Simple import of a small YAML
    Given I make a temp directory
    Then I have a "simple.yaml" file with content:
    """
    -
      foo: 42
      bar: 2024-03-04T22:22:22Z
      t: Hello, world!
    -
      z: 3.14
    """
    Then I run bin/judges with "--verbose import simple.yaml simple.fb"
    Then Stdout contains "Import of 2 facts completed"
    And Exit code is zero

  Scenario: Refuse a third path before appending the YAML
    Given I make a temp directory
    And I run bin/judges with "eval first.fb '$fb.insert.foo = 42'"
    And Exit code is zero
    And I have a "next.yaml" file with content:
    """
    - foo: 43
    """
    When I run bin/judges with "import next.yaml first.fb second.fb"
    Then Exit code is not zero
    And Stdout contains "Exactly two arguments required"
    When I run bin/judges with "inspect first.fb"
    Then Exit code is zero
    And Stdout contains "Facts: 1"
