# Changelog

## 0.7.0

- feat(dart)!: prefix protobuf types with 'Wkt' (#434)
- feat(rpc): add support for RPC timeout (#386)
- chore(generated): require Dart 3.13.3 (#429)
- feat(rpc): export `clientDartVersion` from `service_client.dart` (#388)
- feat: send default gcloud-dart User-Agent on Dart VM requests (#389)
- feat(rpc): make retry logic useable across clients (#373)
- feat(google_cloud_rpc): extract shared RetryRunner and ExponentialRetry (#352)
- chore: update cloud dependencies

## 0.5.5

- feat: track library version usage (#330)
- fix(dart): remove emptying `testing.dart` files (#327)
- chore: update cloud dependencies

## 0.5.4

- feat: add setup and test agentic skills  (#321)
- chore: add CHANGELOG.md to existing published packages (#313)
- feat(storage): support ifMetagenerationNotMatch (#304)
- chore: update cloud dependencies

## 0.5.3

- feat(storage): support ifMetagenerationNotMatch (#304)
- chore: update api sources (#311)
- chore: update librarian to v0.21.0 (#289)
- fix(protobuf): fix `FieldMask` encoding (#257)

## 0.5.2

- fix: `NullValue` serialization and deserialization (#254)
- chore: upgrade to lastest sidekick (#247)
- test(storage): add support for Storage TestBench (#210)

## 0.5.1

- chore: verify handling of `Empty` fields (#208)
- chore: add librarian config (#120)

## 0.5.0

- chore: Update side and API sources and regen (#119)
- fix(dart): Add proto serialization conformance tests (#102)

## 0.4.0

- feat: Create exception subclasses (#101)

## 0.3.0

- fix: Fix `repeated double` decoding (#91)

## 0.2.1

- chore: Single-quoted strings in config/examples (#87)
- test: Add some conformance tests (#93)
- chore: Use workspace analysis for all packages (#88)
- test: Start of showcase conformance tests (#78)
- feat: update using null-safety generator change (#69)
- feat: add isNotDefault extension methods for core proto types (#68)

## 0.2.0

- feat: Move `_gax` functionality to `_rpc` (#67)

## 0.1.0

- fix: ConfigurationException in `fromApiKey` (#64)

## 0.1.1

- initial release
