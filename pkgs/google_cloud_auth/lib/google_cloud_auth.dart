// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// Authentication and credential management for Google Cloud.
library;

export 'src/api_key_credentials.dart';
export 'src/application_default_credentials.dart'
    if (dart.library.js_interop) 'src/application_default_credentials_web.dart'
    show defaultCredentials;
export 'src/compute_engine_credentials.dart' hide internalIsOnComputeEngine;
export 'src/credential_exception.dart';
export 'src/credentials.dart';
export 'src/google_credentials.dart';
export 'src/no_credentials.dart';
export 'src/oauth2_credentials.dart';
export 'src/service_account_credentials.dart';
export 'src/service_account_signer.dart';
export 'src/user_credentials.dart';
export 'src/verifier/token_verification_exception.dart';
export 'src/verifier/token_verifier.dart';
