# Seekspan third-party notices

Windows x64 and Android ARM64 • 1.0.0+1 internal builds • 21 December 2026

Keep this inventory, the [supplemental license texts](THIRD_PARTY_LICENSES.txt) and the **complete Flutter notices** together. Flutter includes the latter as gzip-compressed `NOTICES.Z` under `data/flutter_assets/` on Windows and `assets/flutter_assets/` in the APK. Extract a readable copy for recipients when packaging. Do not remove copyrights, terms, disclaimers or bundled third-party notices. This inventory does not license Seekspan itself.

## Offline image text

The project builds seekspan_ocr.dll and libseekspan_ocr.so from the following sources. The [native build](docs/ARCHITECTURE.md#building-the-ocr-library) pins and verifies them. Include THIRD_PARTY_LICENSES.txt and Flutter notices with both artifacts.

| Upstream | Version or revision | Delivery and terms |
| --- | --- | --- |
| [Tesseract](https://github.com/tesseract-ocr/tesseract/tree/5.5.6) | 5.5.6 | Library, Apache-2.0. Google, Hewlett-Packard and contributors. |
| [Leptonica](https://github.com/DanBloomberg/leptonica/tree/1.87.0) | 1.87.0 | Statically linked, BSD-2-Clause. Keep the included copyright and disclaimer. |
| [tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast/tree/87416418657359cb625c412a48b6e1d6d41c29bd) | 87416418657359cb625c412a48b6e1d6d41c29bd | Unmodified English trained data, Apache-2.0. |
| [Android NDK](https://developer.android.com/ndk) | 28.2.13676358 | Static C++ runtime. LLVM notices and exceptions included. |

The project supplies separate build rules and a C ABI bridge. Upstream source archives are unmodified. No model downloader or system OCR executable is distributed.

## Internal package review

Open Settings → About Seekspan for this inventory, supplemental texts and the Flutter license browser offline. The internal Windows ZIP includes a readable copy of the SDK notices. The ARM64 APK embeds the same three notice resources. Preserve them together and verify the packaged bytes after each build. Final review of embedded dependencies, fonts and delivery is still required.

## Distribution instructions

- **BSD-3-Clause** — retain copyright, terms and disclaimer in binary distribution materials. Observe the non-endorsement condition.
- **MIT** — retain copyright and permission notice. Preserve the exact package wording, including Pointy Castle’s notice.
- **Apache-2.0** — include the license, keep applicable attribution and NOTICE material, and mark modifications to upstream files. AndroidX and other Maven libraries are listed below. Keep the Android Open Source Project attribution for the generated JNI wrapper (Copyright (C) 2006 The Android Open Source Project).
- **CC BY 4.0** — [Material Icons](https://github.com/google/material-design-icons) by Google. Flutter reduced the glyph set. Preserve attribution, the change indication and the [license](https://creativecommons.org/licenses/by/4.0/). The SDK font archive supplies this license text. Retain it pending confirmation of the applicable terms for this exact revision.
- **Public domain** — SQLite core has a [public-domain dedication](https://sqlite.org/copyright.html). Keep its provenance separate from the licensed Dart binding.

## Flutter, native libraries and fonts

| Component and upstream | Resolved version | Role and delivery | Terms and notices |
| --- | --- | --- | --- |
| [Flutter](https://github.com/flutter/flutter/tree/7ba05ddf9b) | 3.50.2 stable | Framework, localization, desktop runner support, Android embedding | BSD-3-Clause and bundled notices |
| [Engine](https://github.com/flutter/flutter/tree/243fd893673d44defeb76ee3f6d310a5f386b419/engine) including sky_engine | 243fd893673d44defeb76ee3f6d310a5f386b419 | flutter_windows.dll and icudtl.dat, libflutter.so, rendering, text, platform and TLS runtime | Flutter license plus complete engine notices including Dart, Skia, ICU and BoringSSL. Individual embedded versions and applicable subsets remain to be mapped. |
| [Dart](https://github.com/dart-lang/sdk/tree/3.14.2) | 3.14.2 | Runtime in engine and AOT output in app.so / libapp.so | BSD-3-Clause and SDK notices. App code retains its own terms. |
| [SQLite](https://sqlite.org/) via [sqlite3.dart](https://github.com/simolus3/sqlite3.dart/releases/tag/sqlite3-3.9.3) | 3.54.1 | sqlite3.dll and libsqlite3.so, private index and peer state | Public domain core, MIT binding |
| [dartjni](https://github.com/dart-lang/native/tree/main/pkgs/jni) | jni 1.2.1 + jni_flutter 1.1.0 | dartjni.dll and libdartjni.so, bridge and Android plugin registration | BSD-3-Clause plus Apache-2.0 for generated Android header wrappers |
| [CameraX core](https://developer.android.com/jetpack/androidx/releases/camera) | 1.5.3 | ARM64 libimage_processing_util_jni.so and libsurface_util_jni.so for camera processing and surfaces | Apache-2.0 plus the [libyuv BSD-3-Clause notice](https://chromium.googlesource.com/libyuv/libyuv/+/refs/heads/main/LICENSE). Embedded libyuv revision unconfirmed. |
| [Material Icons](https://github.com/google/material-design-icons) | Flutter font archive 3012db47f3130e62f7cc0beabff968a33cbec8d8 | Subset MaterialIcons-Regular.otf on both | CC BY 4.0 as supplied. Confirm archive versus upstream repository terms. |
| [Cupertino Icons](https://pub.dev/packages/cupertino_icons/versions/1.0.9) | 1.0.9 | Subset CupertinoIcons.ttf on both | MIT package notice, Copyright (c) 2016 Vladimir Kharlampidi |

## Pub resolution

The links identify the exact hosted archives in pubspec.lock. Each of the 62 LICENSE texts was matched to the extracted Flutter notices. The four SDK entries have placeholder version 0.0.0 in the lock. Use the SDK versions above. Runtime means a release dependency, potentially tree-shaken. Build tools, other-platform implementations and test-only libraries can still appear in Flutter’s generated notices. Preserve the file as supplied.

| Package | Version | Purpose | Scope | Terms |
| --- | --- | --- | --- | --- |
| [args](https://pub.dev/packages/args/versions/2.7.0) | 2.7.0 | Command-line parsing | transitive • runtime | BSD-3-Clause |
| [async](https://pub.dev/packages/async/versions/2.13.1) | 2.13.1 | Asynchronous utilities | transitive • runtime | BSD-3-Clause |
| [boolean_selector](https://pub.dev/packages/boolean_selector/versions/2.1.2) | 2.1.2 | Test selection | transitive • dev only | BSD-3-Clause |
| [characters](https://pub.dev/packages/characters/versions/1.4.1) | 1.4.1 | Unicode grapheme clusters | transitive • runtime | BSD-3-Clause |
| [clock](https://pub.dev/packages/clock/versions/1.1.3) | 1.1.3 | Clock abstraction | transitive • runtime | Apache-2.0 |
| [code_assets](https://pub.dev/packages/code_assets/versions/2.2.0) | 2.2.0 | Native asset descriptions | transitive • build | BSD-3-Clause |
| [collection](https://pub.dev/packages/collection/versions/1.19.1) | 1.19.1 | Collection algorithms | transitive • runtime | BSD-3-Clause |
| [convert](https://pub.dev/packages/convert/versions/3.1.2) | 3.1.2 | Encoders and decoders | transitive • runtime | BSD-3-Clause |
| [crypto](https://pub.dev/packages/crypto/versions/3.0.8) | 3.0.8 | Build asset hashes | transitive • runtime | BSD-3-Clause |
| [cupertino_icons](https://pub.dev/packages/cupertino_icons/versions/1.0.9) | 1.0.9 | Icon font | direct • runtime | MIT |
| [cupertino_ui](https://pub.dev/packages/cupertino_ui/versions/1.1.8) | 1.1.8 | Cupertino widgets | transitive • runtime | BSD-3-Clause |
| [fake_async](https://pub.dev/packages/fake_async/versions/1.3.3) | 1.3.3 | Test clocks | transitive • dev only | Apache-2.0 |
| [ffi](https://pub.dev/packages/ffi/versions/2.2.0) | 2.2.0 | Native memory and calls | direct • runtime | BSD-3-Clause |
| [file](https://pub.dev/packages/file/versions/7.0.1) | 7.0.1 | Filesystem abstraction | transitive • runtime | BSD-3-Clause |
| flutter | Flutter 3.50.2 | Widget framework | direct • runtime | BSD-3-Clause |
| [flutter_lints](https://pub.dev/packages/flutter_lints/versions/6.0.0) | 6.0.0 | Static analysis rules | direct • dev only | BSD-3-Clause |
| flutter_localizations | Flutter 3.50.2 | Locale data | transitive • runtime | BSD-3-Clause |
| flutter_test | Flutter 3.50.2 | Widget test harness | direct • dev only | BSD-3-Clause |
| [glob](https://pub.dev/packages/glob/versions/2.2.0) | 2.2.0 | File matching | transitive • runtime | BSD-3-Clause |
| [hooks](https://pub.dev/packages/hooks/versions/2.2.0) | 2.2.0 | Native build hooks | transitive • build | BSD-3-Clause |
| [intl](https://pub.dev/packages/intl/versions/0.20.3) | 0.20.3 | Formatting and localization | transitive • runtime | BSD-3-Clause |
| [jni](https://pub.dev/packages/jni/versions/1.2.1) | 1.2.1 | Native Java bridge | transitive • runtime | BSD-3-Clause |
| [jni_flutter](https://pub.dev/packages/jni_flutter/versions/1.1.0) | 1.1.0 | Flutter JNI registration | transitive • runtime | BSD-3-Clause |
| [jni_util](https://pub.dev/packages/jni_util/versions/1.0.0) | 1.0.0 | JNI utilities | transitive • runtime | BSD-3-Clause |
| [leak_tracker](https://pub.dev/packages/leak_tracker/versions/11.0.2) | 11.0.2 | Leak detection | transitive • dev only | BSD-3-Clause |
| [leak_tracker_flutter_testing](https://pub.dev/packages/leak_tracker_flutter_testing/versions/3.0.10) | 3.0.10 | Widget leak checks | transitive • dev only | BSD-3-Clause |
| [leak_tracker_testing](https://pub.dev/packages/leak_tracker_testing/versions/3.0.2) | 3.0.2 | Leak assertions | transitive • dev only | BSD-3-Clause |
| [lints](https://pub.dev/packages/lints/versions/6.1.0) | 6.1.0 | Static analysis rules | transitive • dev only | BSD-3-Clause |
| [listen](https://pub.dev/packages/listen/versions/1.0.1) | 1.0.1 | Listener utilities | transitive • runtime | BSD-3-Clause |
| [logging](https://pub.dev/packages/logging/versions/1.3.0) | 1.3.0 | Diagnostic APIs | transitive • runtime | BSD-3-Clause |
| [matcher](https://pub.dev/packages/matcher/versions/0.12.20) | 0.12.20 | Test assertions | transitive • dev only | BSD-3-Clause |
| [material_color_utilities](https://pub.dev/packages/material_color_utilities/versions/0.13.0) | 0.13.0 | Color palettes | transitive • runtime | Apache-2.0 |
| [material_ui](https://pub.dev/packages/material_ui/versions/1.13.0) | 1.13.0 | Material widgets | direct • runtime | BSD-3-Clause |
| [mdns_dart](https://pub.dev/packages/mdns_dart/versions/2.2.2) | 2.2.2 | LAN service discovery | direct • runtime | MIT |
| [meta](https://pub.dev/packages/meta/versions/1.19.0) | 1.19.0 | Dart annotations | transitive • runtime | BSD-3-Clause |
| [native_toolchain_c](https://pub.dev/packages/native_toolchain_c/versions/0.19.6) | 0.19.6 | C build support | transitive • build | BSD-3-Clause |
| [objective_c](https://pub.dev/packages/objective_c/versions/9.6.4) | 9.6.4 | Apple interop | transitive • other platforms | BSD-3-Clause |
| [package_config](https://pub.dev/packages/package_config/versions/3.0.0) | 3.0.0 | Package resolution | transitive • build | BSD-3-Clause |
| [path](https://pub.dev/packages/path/versions/1.9.1) | 1.9.1 | Path manipulation | transitive • runtime | BSD-3-Clause |
| [path_provider](https://pub.dev/packages/path_provider/versions/2.1.6) | 2.1.6 | App storage locations | direct • runtime | BSD-3-Clause |
| [path_provider_android](https://pub.dev/packages/path_provider_android/versions/2.3.1) | 2.3.1 | Android storage locations | transitive • runtime | BSD-3-Clause |
| [path_provider_foundation](https://pub.dev/packages/path_provider_foundation/versions/2.6.0) | 2.6.0 | Apple storage locations | transitive • other platforms | BSD-3-Clause |
| [path_provider_linux](https://pub.dev/packages/path_provider_linux/versions/2.2.2) | 2.2.2 | Linux storage locations | transitive • other platforms | BSD-3-Clause |
| [path_provider_platform_interface](https://pub.dev/packages/path_provider_platform_interface/versions/2.1.3) | 2.1.3 | Platform contracts | transitive • runtime | BSD-3-Clause |
| [path_provider_windows](https://pub.dev/packages/path_provider_windows/versions/2.3.0) | 2.3.0 | Windows storage locations | transitive • runtime | BSD-3-Clause |
| [platform](https://pub.dev/packages/platform/versions/3.2.0) | 3.2.0 | Host platform queries | transitive • runtime | BSD-3-Clause |
| [plugin_platform_interface](https://pub.dev/packages/plugin_platform_interface/versions/2.1.8) | 2.1.8 | Platform plugin contracts | transitive • runtime | BSD-3-Clause |
| [pointycastle](https://pub.dev/packages/pointycastle/versions/4.0.0) | 4.0.0 | Identity and streaming digests | direct • runtime | MIT |
| [process](https://pub.dev/packages/process/versions/5.0.6) | 5.0.6 | Process abstraction | transitive • runtime | BSD-3-Clause |
| [pub_semver](https://pub.dev/packages/pub_semver/versions/2.2.1) | 2.2.1 | Version constraints | transitive • runtime | BSD-3-Clause |
| [qr](https://pub.dev/packages/qr/versions/4.0.1) | 4.0.1 | QR encoding | direct • runtime | BSD-3-Clause |
| [record_use](https://pub.dev/packages/record_use/versions/1.1.1) | 1.1.1 | Build usage recording | transitive • build | BSD-3-Clause |
| sky_engine | Flutter 3.50.2 | SDK integration | transitive • runtime | Engine notices |
| [source_span](https://pub.dev/packages/source_span/versions/1.10.2) | 1.10.2 | Source diagnostics | transitive • runtime | BSD-3-Clause |
| [sqlite3](https://pub.dev/packages/sqlite3/versions/3.9.3) | 3.9.3 | SQLite bindings and asset hook | direct • runtime | MIT |
| [stack_trace](https://pub.dev/packages/stack_trace/versions/1.12.2) | 1.12.2 | Test stack traces | transitive • dev only | BSD-3-Clause |
| [stream_channel](https://pub.dev/packages/stream_channel/versions/2.1.4) | 2.1.4 | Test messaging | transitive • dev only | BSD-3-Clause |
| [string_scanner](https://pub.dev/packages/string_scanner/versions/1.4.1) | 1.4.1 | Parsing | transitive • runtime | BSD-3-Clause |
| [term_glyph](https://pub.dev/packages/term_glyph/versions/1.2.2) | 1.2.2 | Diagnostic symbols | transitive • runtime | BSD-3-Clause |
| [test_api](https://pub.dev/packages/test_api/versions/0.7.14) | 0.7.14 | Test runtime | transitive • dev only | BSD-3-Clause |
| [typed_data](https://pub.dev/packages/typed_data/versions/1.4.0) | 1.4.0 | Byte buffers | transitive • runtime | BSD-3-Clause |
| [vector_math](https://pub.dev/packages/vector_math/versions/2.4.3) | 2.4.3 | Widget geometry | transitive • runtime | BSD-3-Clause |
| [vm_service](https://pub.dev/packages/vm_service/versions/15.4.0) | 15.4.0 | Dart VM test services | transitive • dev only | BSD-3-Clause |
| [web](https://pub.dev/packages/web/versions/1.1.2) | 1.1.2 | Web bindings | transitive • other platforms | BSD-3-Clause |
| [xdg_directories](https://pub.dev/packages/xdg_directories/versions/1.1.0) | 1.1.0 | Linux directories | transitive • other platforms | BSD-3-Clause |
| [yaml](https://pub.dev/packages/yaml/versions/3.1.4) | 3.1.4 | YAML parsing | transitive • runtime | MIT |

## Android release runtime

Resolved with Gradle releaseRuntimeClasspath for ARM64. Treat all external modules below as potentially distributed unless marked metadata, including transitive ones. Shrinking may remove classes. Links point to the exact publisher metadata. The two local Gradle project IDs use placeholder 1.0 and map to the JNI Pub rows above. Google Maven, Maven Central and Flutter's engine repository are the sources. Retain the Apache text and all applicable notices. The CameraX exception is additive.

| Coordinate | Version | Purpose | Terms |
| --- | --- | --- | --- |
| [androidx.activity:activity](https://dl.google.com/dl/android/maven2/androidx/activity/activity/1.8.1/activity-1.8.1.pom) | 1.8.1 | Activity integration | Apache-2.0 |
| [androidx.annotation:annotation-experimental](https://dl.google.com/dl/android/maven2/androidx/annotation/annotation-experimental/1.4.1/annotation-experimental-1.4.1.pom) | 1.4.1 | Opt-in annotations | Apache-2.0 |
| [androidx.annotation:annotation-jvm](https://dl.google.com/dl/android/maven2/androidx/annotation/annotation-jvm/1.8.1/annotation-jvm-1.8.1.pom) | 1.8.1 | JVM annotations | Apache-2.0 |
| [androidx.annotation:annotation](https://dl.google.com/dl/android/maven2/androidx/annotation/annotation/1.8.1/annotation-1.8.1.pom) | 1.8.1 | Annotations (metadata) | Apache-2.0 |
| [androidx.appcompat:appcompat-resources](https://dl.google.com/dl/android/maven2/androidx/appcompat/appcompat-resources/1.1.0/appcompat-resources-1.1.0.pom) | 1.1.0 | Resource compatibility | Apache-2.0 |
| [androidx.appcompat:appcompat](https://dl.google.com/dl/android/maven2/androidx/appcompat/appcompat/1.1.0/appcompat-1.1.0.pom) | 1.1.0 | UI compatibility | Apache-2.0 |
| [androidx.arch.core:core-common](https://dl.google.com/dl/android/maven2/androidx/arch/core/core-common/2.2.0/core-common-2.2.0.pom) | 2.2.0 | Architecture primitives | Apache-2.0 |
| [androidx.arch.core:core-runtime](https://dl.google.com/dl/android/maven2/androidx/arch/core/core-runtime/2.2.0/core-runtime-2.2.0.pom) | 2.2.0 | Architecture executors | Apache-2.0 |
| [androidx.camera.featurecombinationquery:featurecombinationquery](https://dl.google.com/dl/android/maven2/androidx/camera/featurecombinationquery/featurecombinationquery/1.5.3/featurecombinationquery-1.5.3.pom) | 1.5.3 | Camera capability queries | Apache-2.0 |
| [androidx.camera:camera-camera2](https://dl.google.com/dl/android/maven2/androidx/camera/camera-camera2/1.5.3/camera-camera2-1.5.3.pom) | 1.5.3 | Camera2 backend | Apache-2.0 |
| [androidx.camera:camera-core](https://dl.google.com/dl/android/maven2/androidx/camera/camera-core/1.5.3/camera-core-1.5.3.pom) | 1.5.3 | Camera pipeline and JNI | Apache-2.0 + libyuv BSD-3-Clause |
| [androidx.camera:camera-lifecycle](https://dl.google.com/dl/android/maven2/androidx/camera/camera-lifecycle/1.5.3/camera-lifecycle-1.5.3.pom) | 1.5.3 | Lifecycle binding | Apache-2.0 |
| [androidx.camera:camera-video](https://dl.google.com/dl/android/maven2/androidx/camera/camera-video/1.5.3/camera-video-1.5.3.pom) | 1.5.3 | Video support in CameraX graph | Apache-2.0 |
| [androidx.camera:camera-view](https://dl.google.com/dl/android/maven2/androidx/camera/camera-view/1.5.3/camera-view-1.5.3.pom) | 1.5.3 | Camera preview | Apache-2.0 |
| [androidx.collection:collection](https://dl.google.com/dl/android/maven2/androidx/collection/collection/1.1.0/collection-1.1.0.pom) | 1.1.0 | Collections | Apache-2.0 |
| [androidx.concurrent:concurrent-futures-ktx](https://dl.google.com/dl/android/maven2/androidx/concurrent/concurrent-futures-ktx/1.1.0/concurrent-futures-ktx-1.1.0.pom) | 1.1.0 | Kotlin async adapters | Apache-2.0 |
| [androidx.concurrent:concurrent-futures](https://dl.google.com/dl/android/maven2/androidx/concurrent/concurrent-futures/1.1.0/concurrent-futures-1.1.0.pom) | 1.1.0 | Async tasks | Apache-2.0 |
| [androidx.core:core-ktx](https://dl.google.com/dl/android/maven2/androidx/core/core-ktx/1.13.1/core-ktx-1.13.1.pom) | 1.13.1 | Kotlin platform extensions | Apache-2.0 |
| [androidx.core:core](https://dl.google.com/dl/android/maven2/androidx/core/core/1.13.1/core-1.13.1.pom) | 1.13.1 | Platform compatibility | Apache-2.0 |
| [androidx.cursoradapter:cursoradapter](https://dl.google.com/dl/android/maven2/androidx/cursoradapter/cursoradapter/1.0.0/cursoradapter-1.0.0.pom) | 1.0.0 | Cursor adapters | Apache-2.0 |
| [androidx.customview:customview](https://dl.google.com/dl/android/maven2/androidx/customview/customview/1.0.0/customview-1.0.0.pom) | 1.0.0 | View helpers | Apache-2.0 |
| [androidx.drawerlayout:drawerlayout](https://dl.google.com/dl/android/maven2/androidx/drawerlayout/drawerlayout/1.0.0/drawerlayout-1.0.0.pom) | 1.0.0 | Drawer widgets | Apache-2.0 |
| [androidx.exifinterface:exifinterface](https://dl.google.com/dl/android/maven2/androidx/exifinterface/exifinterface/1.4.2/exifinterface-1.4.2.pom) | 1.4.2 | Image metadata | Apache-2.0 |
| [androidx.fragment:fragment](https://dl.google.com/dl/android/maven2/androidx/fragment/fragment/1.7.1/fragment-1.7.1.pom) | 1.7.1 | Fragment host | Apache-2.0 |
| [androidx.interpolator:interpolator](https://dl.google.com/dl/android/maven2/androidx/interpolator/interpolator/1.0.0/interpolator-1.0.0.pom) | 1.0.0 | UI timing | Apache-2.0 |
| [androidx.lifecycle:lifecycle-common-java8](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-common-java8/2.7.0/lifecycle-common-java8-2.7.0.pom) | 2.7.0 | Lifecycle and common java8 | Apache-2.0 |
| [androidx.lifecycle:lifecycle-common](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-common/2.7.0/lifecycle-common-2.7.0.pom) | 2.7.0 | Lifecycle and common | Apache-2.0 |
| [androidx.lifecycle:lifecycle-livedata-core-ktx](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-livedata-core-ktx/2.7.0/lifecycle-livedata-core-ktx-2.7.0.pom) | 2.7.0 | Lifecycle and livedata core ktx | Apache-2.0 |
| [androidx.lifecycle:lifecycle-livedata-core](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-livedata-core/2.7.0/lifecycle-livedata-core-2.7.0.pom) | 2.7.0 | Lifecycle and livedata core | Apache-2.0 |
| [androidx.lifecycle:lifecycle-livedata](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-livedata/2.7.0/lifecycle-livedata-2.7.0.pom) | 2.7.0 | Lifecycle and livedata | Apache-2.0 |
| [androidx.lifecycle:lifecycle-process](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-process/2.7.0/lifecycle-process-2.7.0.pom) | 2.7.0 | Lifecycle and process | Apache-2.0 |
| [androidx.lifecycle:lifecycle-runtime](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-runtime/2.7.0/lifecycle-runtime-2.7.0.pom) | 2.7.0 | Lifecycle and runtime | Apache-2.0 |
| [androidx.lifecycle:lifecycle-viewmodel-savedstate](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-viewmodel-savedstate/2.7.0/lifecycle-viewmodel-savedstate-2.7.0.pom) | 2.7.0 | Lifecycle and viewmodel savedstate | Apache-2.0 |
| [androidx.lifecycle:lifecycle-viewmodel](https://dl.google.com/dl/android/maven2/androidx/lifecycle/lifecycle-viewmodel/2.7.0/lifecycle-viewmodel-2.7.0.pom) | 2.7.0 | Lifecycle and viewmodel | Apache-2.0 |
| [androidx.loader:loader](https://dl.google.com/dl/android/maven2/androidx/loader/loader/1.0.0/loader-1.0.0.pom) | 1.0.0 | Loader lifecycle | Apache-2.0 |
| [androidx.profileinstaller:profileinstaller](https://dl.google.com/dl/android/maven2/androidx/profileinstaller/profileinstaller/1.3.1/profileinstaller-1.3.1.pom) | 1.3.1 | Startup profiles | Apache-2.0 |
| [androidx.savedstate:savedstate](https://dl.google.com/dl/android/maven2/androidx/savedstate/savedstate/1.2.1/savedstate-1.2.1.pom) | 1.2.1 | State restoration | Apache-2.0 |
| [androidx.startup:startup-runtime](https://dl.google.com/dl/android/maven2/androidx/startup/startup-runtime/1.1.1/startup-runtime-1.1.1.pom) | 1.1.1 | Component initialization | Apache-2.0 |
| [androidx.tracing:tracing-ktx](https://dl.google.com/dl/android/maven2/androidx/tracing/tracing-ktx/1.2.0/tracing-ktx-1.2.0.pom) | 1.2.0 | Tracing extensions | Apache-2.0 |
| [androidx.tracing:tracing](https://dl.google.com/dl/android/maven2/androidx/tracing/tracing/1.2.0/tracing-1.2.0.pom) | 1.2.0 | Platform tracing | Apache-2.0 |
| [androidx.vectordrawable:vectordrawable-animated](https://dl.google.com/dl/android/maven2/androidx/vectordrawable/vectordrawable-animated/1.1.0/vectordrawable-animated-1.1.0.pom) | 1.1.0 | Animated vector resources | Apache-2.0 |
| [androidx.vectordrawable:vectordrawable](https://dl.google.com/dl/android/maven2/androidx/vectordrawable/vectordrawable/1.1.0/vectordrawable-1.1.0.pom) | 1.1.0 | Vector resources | Apache-2.0 |
| [androidx.versionedparcelable:versionedparcelable](https://dl.google.com/dl/android/maven2/androidx/versionedparcelable/versionedparcelable/1.1.1/versionedparcelable-1.1.1.pom) | 1.1.1 | Parcel compatibility | Apache-2.0 |
| [androidx.viewpager:viewpager](https://dl.google.com/dl/android/maven2/androidx/viewpager/viewpager/1.0.0/viewpager-1.0.0.pom) | 1.0.0 | Page containers | Apache-2.0 |
| [androidx.window.extensions.core:core](https://dl.google.com/dl/android/maven2/androidx/window/extensions/core/core/1.0.0/core-1.0.0.pom) | 1.0.0 | Window extensions | Apache-2.0 |
| [androidx.window:window-java](https://dl.google.com/dl/android/maven2/androidx/window/window-java/1.2.0/window-java-1.2.0.pom) | 1.2.0 | Java window adapters | Apache-2.0 |
| [androidx.window:window](https://dl.google.com/dl/android/maven2/androidx/window/window/1.2.0/window-1.2.0.pom) | 1.2.0 | Window integration | Apache-2.0 |
| [com.getkeepsafe.relinker:relinker](https://repo.maven.apache.org/maven2/com/getkeepsafe/relinker/relinker/1.4.5/relinker-1.4.5.pom) | 1.4.5 | Native library loading | Apache-2.0 |
| [com.google.auto.value:auto-value-annotations](https://repo.maven.apache.org/maven2/com/google/auto/value/auto-value-annotations/1.6.3/auto-value-annotations-1.6.3.pom) | 1.6.3 | Generated value annotations | Apache-2.0 via auto-value-parent 1.6.3 → auto-parent 7 |
| [com.google.guava:listenablefuture](https://repo.maven.apache.org/maven2/com/google/guava/listenablefuture/1.0/listenablefuture-1.0.pom) | 1.0 | Future interface | Apache-2.0 via guava-parent 26.0-android |
| [com.google.zxing:core](https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.4/core-3.5.4.pom) | 3.5.4 | Offline QR decoding | Apache-2.0 via zxing-parent 3.5.4 |
| [io.flutter:arm64_v8a_release](https://storage.googleapis.com/download.flutter.io/io/flutter/arm64_v8a_release/1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419/arm64_v8a_release-1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419.pom) | 1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419 | ARM64 engine | Flutter and engine notices |
| [io.flutter:flutter_embedding_release](https://storage.googleapis.com/download.flutter.io/io/flutter/flutter_embedding_release/1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419/flutter_embedding_release-1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419.pom) | 1.0.0-243fd893673d44defeb76ee3f6d310a5f386b419 | Engine embedding | Flutter and engine notices |
| [org.jetbrains.kotlin:kotlin-stdlib](https://repo.maven.apache.org/maven2/org/jetbrains/kotlin/kotlin-stdlib/2.4.20/kotlin-stdlib-2.4.20.pom) | 2.4.20 | Kotlin runtime | Apache-2.0 |
| [org.jetbrains.kotlinx:kotlinx-coroutines-android](https://repo.maven.apache.org/maven2/org/jetbrains/kotlinx/kotlinx-coroutines-android/1.8.1/kotlinx-coroutines-android-1.8.1.pom) | 1.8.1 | Android coroutine dispatch | Apache-2.0 |
| [org.jetbrains.kotlinx:kotlinx-coroutines-bom](https://repo.maven.apache.org/maven2/org/jetbrains/kotlinx/kotlinx-coroutines-bom/1.8.1/kotlinx-coroutines-bom-1.8.1.pom) | 1.8.1 | Version alignment (metadata) | Apache-2.0 |
| [org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm](https://repo.maven.apache.org/maven2/org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.8.1/kotlinx-coroutines-core-jvm-1.8.1.pom) | 1.8.1 | JVM coroutines | Apache-2.0 |
| [org.jetbrains.kotlinx:kotlinx-coroutines-core](https://repo.maven.apache.org/maven2/org/jetbrains/kotlinx/kotlinx-coroutines-core/1.8.1/kotlinx-coroutines-core-1.8.1.pom) | 1.8.1 | Coroutine APIs (metadata) | Apache-2.0 |
| [org.jetbrains:annotations](https://repo.maven.apache.org/maven2/org/jetbrains/annotations/23.0.0/annotations-23.0.0.pom) | 23.0.0 | JVM annotations | Apache-2.0 |
| [org.jspecify:jspecify](https://repo.maven.apache.org/maven2/org/jspecify/jspecify/1.0.0/jspecify-1.0.0.pom) | 1.0.0 | Nullness annotations | Apache-2.0 |

## Build and verification boundary

- Flutter 3.50.2 and Dart 3.14.2 also supply development tools. Gradle 9.5.0, Android Gradle Plugin 9.3.1 and Kotlin Gradle Plugin 2.4.20 build the APK. AndroidX Test runner 1.7.0 and JUnit 4.13.2 are instrumentation-only. See [Gradle](https://github.com/gradle/gradle/blob/v9.5.0/LICENSE), [Android tools](https://android.googlesource.com/platform/tools/base/), [Kotlin](https://github.com/JetBrains/kotlin/blob/master/license/LICENSE.txt), [AndroidX Test](https://github.com/android/android-test) and [JUnit](https://github.com/junit-team/junit4/blob/main/LICENSE-junit.txt). These tools do not ship as applications. The Kotlin runtime does ship.
- Host inputs also include Android Studio JBR, SDK/NDK, CMake, MSBuild, MSVC and Windows SDK. Review tool licenses and redistributable terms separately before adding a Windows runtime or installer. No separately packaged VC runtime or JVM was found in the inspected runner directory.
- The Android POMs were checked directly, including inherited licenses from Auto, Guava and ZXing. Flutter POMs lack license fields. Use the SDK licenses and engine notices. Both CameraX ARM64 libraries match the core AAR byte for byte. The CameraX POM also identifies libyuv. The JNI source bundle contains an Apache-licensed generated wrapper. No claim is made that an empty POM or a missing archive NOTICE eliminates attribution duties.
- Recheck the final signed packages, fonts, native and statically linked components, embedded versions, independently supplied notices and accessibility of the full texts to recipients. Coverage of embedded dependencies and any additional installer components remains open. This file is a technical inventory pending distribution review.
