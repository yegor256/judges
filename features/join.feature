# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

Feature: Join
  I want to join two factbases

  Scenario: Simple join of two small factbases
    Given I make a temp directory
    Then I run bin/judges with "--verbose eval first.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "--verbose eval second.fb '$fb.insert.foo = 42'"
    Then I run bin/judges with "update . first.fb"
    Then I run bin/judges with "update . second.fb"
    Then I run bin/judges with "join first.fb second.fb"
    Then Exit code is zero
    And Stdout contains "joined"

  Scenario: Refuse a third factbase before joining the first two
    Given I make a temp directory
    And I run bin/judges with "eval first.fb '$fb.insert.foo = 42'"
    And Exit code is zero
    And I run bin/judges with "eval second.fb '$fb.insert.foo = 43'"
    And Exit code is zero
    And I remember the bytes of "first.fb"
    When I run bin/judges with "join first.fb second.fb third.fb"
    Then Exit code is not zero
    And Stdout contains "Exactly two arguments required"
    And "first.fb" is byte-for-byte unchanged
