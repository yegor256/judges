# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

Feature: Force a fresh print

  Scenario: Replace an edited report even when its cache is current
    Given I make a temp directory
    When I run bin/judges with "--offline eval base.fb '$fb.insert.what = 42'"
    Then Exit code is zero
    When I run bin/judges with "--offline print --format=yaml base.fb report.yml"
    Then Exit code is zero
    Given I have a "report.yml" file with content:
      """
      manually edited
      """
    When I run bin/judges with "--offline print --format=yaml base.fb report.yml"
    Then Exit code is zero
    And report.yml contains "manually edited"
    When I run bin/judges with "--offline print --format=yaml --force base.fb report.yml"
    Then Exit code is zero
    And report.yml contains "what: 42"
