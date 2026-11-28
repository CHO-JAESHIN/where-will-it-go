# 어디까지올라가는거에요?

Windows에서 RAM, CPU, GPU와 실행 중인 프로그램의 사용량을 보여주는 데스크톱 도구입니다.

## 공개 및 저작권
- 저작권 표시: Copyright (c) 2026 JAESHIN
- 라이선스: MIT. 소스와 이 프로젝트의 구성물을 사용, 수정, 재배포할 수 있습니다. 재배포할 때 `LICENSE`의 저작권 및 허가 문구를 함께 포함해 주세요.
- Windows, PowerShell, .NET Framework 등 Microsoft 구성 요소는 각자의 별도 조건을 따릅니다.

## 패키지 구성
- `release/어디까지올라가는거에요？.exe`: 포함된 원본 소스로 2026-11-28에 다시 빌드한 실행 파일
- `src/WhereWillItGoLauncher.cs`: 실행 시작 코드
- `src/app.ps1`: 기존 배포 EXE에서 추출한 앱 원본 스크립트
- `src/WhereWillItGo-icon.ico`: 기존 배포 EXE에서 추출한 아이콘
- `build.ps1`: Windows 내장 .NET Framework C# 컴파일러를 이용한 재빌드 스크립트
- `LICENSE`: MIT 라이선스
- `보안_검토.txt`: 검토 범위와 알려진 보안 주의점
- `SHA256SUMS.txt`: 배포 파일 확인용 SHA-256 목록

## 실행
압축을 풀고 `release/어디까지올라가는거에요？.exe`를 실행합니다. 설치와 인터넷 연결은 필요하지 않습니다.

## 개인정보
실행 중인 프로세스의 이름, PID, 메모리·CPU·GPU 사용량과 실행 위치 일부를 화면에 표시합니다. 최대 7일의 사용량 기록은 `%LOCALAPPDATA%\WhereWillItGo\History` 아래에 저장되고 오래된 기록부터 정리됩니다. 화면이나 기록을 공유하기 전에 개인 경로와 실행 중인 앱 이름을 확인하세요.

## 보안 주의
앱은 EXE 안의 PowerShell 스크립트를 사용자 AppData에 풀고 숨김 PowerShell 창으로 실행합니다. 실행 명령에 `-ExecutionPolicy Bypass`가 포함되어 있어 SmartScreen/백신 경고가 생길 수 있습니다. 현재 EXE는 디지털 서명이 없습니다. 소스 기반 빌드가 성공했고 Defender 사용자 지정 검사에서 탐지되지 않았지만, 이것이 무위험을 보증하지는 않습니다. 경고를 무시하라고 안내하지 마세요.

## 재빌드
PowerShell에서 이 폴더의 `build.ps1`을 실행합니다. `-OutputPath`를 지정해 기본 실행 파일을 덮어쓰지 않고 별도 위치에 빌드할 수도 있습니다.

## 이전 ZIP
기존 `메모리 사용량 체크.zip`은 이 패키지의 실행 파일과 다릅니다. 이 새 패키지를 사용하세요.
