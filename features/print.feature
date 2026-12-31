# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

Feature: Print
  I want to print a factbase

  Scenario: Simple print of a small factbase, to YAML
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "print --format=yaml simple.fb simple.yml"
    Then Stdout contains "printed"
    And Exit code is zero

  Scenario: Simple print of a small factbase, to HTML
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "print --format=html simple.fb simple.html"
    Then Stdout contains "printed"
    And Exit code is zero

  Scenario: Simple print of a small factbase, to HTML, in offline mode
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "--offline print --format=html simple.fb simple.html"
    Then Stdout contains "printed"
    Then simple.html doesn't contain "sha256-offline"
    And Exit code is zero

  Scenario: Simple print of a small factbase, to JSON
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "print --format=json simple.fb simple.json"
    Then Stdout contains "printed"
    And Exit code is zero

  Scenario: Simple print of a small factbase, to XML
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "print --format=xml --auto simple.fb"
    Then Stdout contains "printed"
    And Exit code is zero
    And simple.xml lists integer foo values "42"

  Scenario: Simple print of a small factbase, to XML, with a query
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 43'"
    Then I run bin/judges with "print --format=xml '--query=(eq foo 43)' --auto simple.fb"
    Then Stdout contains "printed"
    And Exit code is zero
    And simple.xml lists integer foo values "43"

  Scenario: Print an empty XML selection
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    And Exit code is zero
    Then I run bin/judges with "print --format=xml '--query=(eq foo 99)' --auto simple.fb"
    And Exit code is zero
    Then simple.xml lists integer foo values ""

  Scenario: Print twice, without --force
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval simple.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "print --auto simple.fb"
    Then Stdout contains "printed"
    Then I run bin/judges with "print --auto simple.fb"
    Then Stdout contains "No need to print"
    And Exit code is zero
