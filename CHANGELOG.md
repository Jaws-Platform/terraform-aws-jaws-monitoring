# Changelog

## [0.12.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.11.0...v0.12.0) (2026-12-02)


### Features

* **guardrails:** add budgets, anomaly detection and a guard that sweeps and checks instances ([#39](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/39)) ([1b55ac6](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/1b55ac696da143b7d1e8d6b514adbfff6426352e))

## [0.11.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.10.0...v0.11.0) (2026-12-02)


### ⚠ BREAKING CHANGES

* **monitoring-node:** turn the cpu credit balance alert off by default ([#38](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/38))

### Features

* **monitoring-node:** show databricks spend per job, sql warehouse and serving endpoint ([#36](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/36)) ([7121375](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/71213753c5c17634ce96e350c9c9c0d71be84429))
* **monitoring-node:** turn the cpu credit balance alert off by default ([#38](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/38)) ([7aa7462](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/7aa7462ecb8f4e7c83a1a07f44dc30143b9cbf63))

## [0.10.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.9.2...v0.10.0) (2026-12-02)


### Features

* **monitoring-node:** add provider budgets, budget alert levels, alert toggles and budget charts ([#34](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/34)) ([3c61df1](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/3c61df1dbcae9cdd9902dd16d90818031d8e2536))

## [0.9.2](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.9.1...v0.9.2) (2026-11-30)


### Bug Fixes

* **monitoring-node:** stop replacing the node while it is stopped ([#29](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/29)) ([26f1914](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/26f1914ab7fc142809f604ac760885a1f95e4987))

## [0.9.1](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.9.0...v0.9.1) (2026-11-23)


### Bug Fixes

* **billing-normalizer:** match focus exports' lowercase billing_period folders ([#26](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/26)) ([d1f5d2c](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/d1f5d2c89844ade224c51f0de655e55811a5a6a9))
* **monitoring-node:** spell the off-hours schedule's alias field as scheduler expects ([#28](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/28)) ([1f1639e](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/1f1639ea5740646b58a187f8b9c646fd9dadfb28))

## [0.9.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.8.2...v0.9.0) (2026-11-23)


### Features

* **monitoring-node:** show an off-hours page at the domain while the node is stopped ([#24](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/24)) ([01ef135](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/01ef135d6dda5b5ed5d907b38be3a2b634a58f93))

## [0.8.2](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.8.1...v0.8.2) (2026-11-23)


### Bug Fixes

* **monitoring-node:** format the data volume with a label XFS accepts ([#21](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/21)) ([3424a00](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/3424a008649736c1afa36112967f5fb4f243e11d))

## [0.8.1](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.8.0...v0.8.1) (2026-11-22)


### Bug Fixes

* **monitoring-node:** keep resolving the pinned image after amazon deprecates it ([#19](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/19)) ([255153a](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/255153a457c9e8f18779a815808a38ac335ae7f5))

## [0.8.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.7.0...v0.8.0) (2026-11-22)


### Features

* **monitoring-node:** add an off-hours schedule, a watchdog, and the root module ([#17](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/17)) ([f97c840](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/f97c840ca9a1845ff9ec46311c5926cf6adfdd08))

## [0.7.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.6.0...v0.7.0) (2026-11-22)


### Features

* **monitoring-node:** add the cost project, databricks and tasks dashboards ([#15](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/15)) ([5ff7fb4](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/5ff7fb4c819c914a9e351814f74dc79478050568))

## [0.6.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.5.0...v0.6.0) (2026-11-22)


### Features

* add the cost model, the cost alerts and the cost overview to the monitoring node ([#12](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/12)) ([1657654](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/16576548b51c1a16a2ac3db30e0eed876758c2cb))

## [0.5.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.4.0...v0.5.0) (2026-11-22)


### Features

* load the cost data onto the monitoring node and watch its pipeline ([#10](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/10)) ([fe0587a](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/fe0587a915dc226c710078fadc0bd9bc15da8cc3))

## [0.4.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.3.0...v0.4.0) (2026-11-22)


### Features

* add host monitoring to the monitoring node ([#8](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/8)) ([d99fa1f](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/d99fa1f8e12cd8b08e3c43a3532e48fcd0431ea5))

## [0.3.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.2.0...v0.3.0) (2026-11-22)


### Features

* add the monitoring node ([#6](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/6)) ([2e11926](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/2e11926abd5726c6076c8009fa6ceca57e05f9f7))

## [0.2.0](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/compare/v0.1.0...v0.2.0) (2026-11-21)


### Features

* add the billing normalizer ([#3](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/3)) ([abc577e](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/abc577e7895ab234618a0e3777374c4d1f11a63d))

## 0.1.0 (2026-11-21)


### Features

* add the billing bucket and the AWS billing export ([#1](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/issues/1)) ([5693a59](https://github.com/Jaws-Platform/terraform-aws-jaws-monitoring/commit/5693a599f5c3ceec2324dc9408d8cf9cb0504182))
