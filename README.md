# LabSimulator (Beta)

**Practice experiments, record observations, and explore results.**

LabSimulator is an early-stage beta educational project for science learners. It brings experiment preparation, measurement recording, and analysis into an Apple-platform workspace. The project currently focuses on chemistry education. Its long-term goal is to become a professional tool for chemistry and chemical engineering, allowing users to simulate and explore experiments before performing them in the laboratory.

[한국어 소개](#한국어) · [Getting started](#getting-started) · [Contributing](CONTRIBUTING.md)



## Explore the project

- **Prepare** with interactive experiment simulations, including acid–base titration.
- **Record** observations and measurements in experiment projects.
- **Analyze** data and export tables and charts for reports.
- **Explore LabSpace**, an experimental 3D laboratory environment under development.

The project is under active development. Features and platform support vary. Experimental models and calculations need continued review against authoritative sources.

## Getting started

Open `LabSimulator.xcodeproj` in Xcode with the iOS 26 and macOS 26 SDKs. Select the `LabSimulator` scheme for the main app or `LabSpace` for the experimental macOS 3D environment. The main app targets iPad, Mac, and iPhone, with features varying by platform.

To build the main app without code signing:

```sh
xcodebuild -project LabSimulator.xcodeproj -scheme LabSimulator \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

Run the chemistry engine's tests with:

```sh
swift test --package-path Packages/ChemCore --scratch-path /tmp/LabSimulator-ChemCore
```

The app runs without server configuration. Running on a physical device requires selecting your own Apple development team and bundle identifier in Xcode.

### Optional sync

The app runs fully offline; record sync is optional and available only in Debug builds. It is configured in one of two ways:

- Local backend: environment variables `LAB_RECORD_SYNC_URL` and `LAB_RECORD_SYNC_PUBLIC_KEY`, read from the process environment (for example, an Xcode scheme). Only `http://127.0.0.1:55441` or `http://127.0.0.1:55541` is accepted as the URL.
- Hosted backend: build settings `LAB_STAGING_URL` and `LAB_STAGING_PUBLISHABLE_KEY`, which `Config/Debug-Info.plist` passes into the app's Info.plist. The URL must have the form `https://<project-ref>.supabase.co`.

In both cases the key must be a publishable key (`sb_publishable_…`). Example values only:

```sh
LAB_RECORD_SYNC_URL=http://127.0.0.1:55441
LAB_RECORD_SYNC_PUBLIC_KEY=sb_publishable_<your-key>
```

This repository contains no backend (no `supabase/` directory or migrations); you must provide your own.

## Project map

| Path | Contents |
| --- | --- |
| `App/` | Main app, experiments, recording, and analysis |
| `Packages/ChemCore/` | Swift chemistry calculations and tests |
| `LabSpace/` | Experimental 3D laboratory |
| `LabSimulatorTests/`, `LabSpaceTests/` | App and 3D environment tests |
| `Design/licenses/` | Third-party font licenses |
| `App/Resources/Licenses/` | Bundled third-party license texts |

## Contributing

Students, educators, scientists, designers, and developers can help improve explanations, validate calculations, report issues, and contribute code. See [CONTRIBUTING.md](CONTRIBUTING.md).

## 한국어

LabSimulator 베타는 실험 전 시뮬레이션, 실험 중 측정값 기록, 실험 후 데이터 분석을 돕는 학습용 프로젝트입니다. 현재는 화학 실험 학습을 중심으로 개발하고 있으며, 앞으로 화학 및 화학공학 분야에서 실제 실험에 앞서 조건과 과정을 시뮬레이션해 볼 수 있는 전문 도구로 발전하는 것을 목표로 합니다.

프로젝트는 개발 중입니다. 현재 화면과 기능은 기기별로 다를 수 있으며, 실험 모델과 계산은 근거 자료를 통한 지속적인 검토가 필요합니다. 오류 제보, 교육 내용과 계산 검토, 접근성 개선, 번역과 코드 기여를 환영합니다.

소스 코드와 프로젝트 자체 제작 자산의 저작권은 권리자가 보유하며, 별도 허락 없는 상업적 이용은 허용하지 않습니다. 모델, 텍스처, 이미지, 아이콘과 카탈로그 JSON 텍스트 등 자체 제작 비코드 자산은 GitHub 외부에서의 재배포에도 별도 허락이 필요합니다. 공개 저장소에 포함되는 경우 GitHub 서비스 내 열람과 포크에는 GitHub 약관이 적용됩니다. 서드파티 자료는 각자의 라이선스를 따르며 `THIRD_PARTY_NOTICES.md`에 정리되어 있습니다.

## Third-party resources

Bundled third-party materials (fonts, icons, hazard pictograms, and a conversion tool) are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), with license texts in [`App/Resources/Licenses/`](App/Resources/Licenses/). They remain under their own licenses.

## License

- Project-owned source code: [all rights reserved](LICENSE); commercial use requires prior permission.
- Project-made non-code assets (3D models, textures, images, icons, and catalog JSON text): all rights reserved; redistribution and commercial use require separate permission. When included in a public repository, viewing and forking through GitHub are governed by GitHub’s terms.
- Third-party materials retain their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Catalog numbers are examples or literature values, not verified laboratory data.
