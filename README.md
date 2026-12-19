# jung test (`jung_test_vibe`)

읽은 책과 읽고 싶은 책을 기록하는 Flutter 앱입니다.

## 기본 정보
- **앱 표시 이름**: `jung test`
- **패키지 ID**: `com.jin.jung_test_vibe`
- **상태 관리 / 저장**: `ChangeNotifier` (`provider`) + `shared_preferences`
- **지원 기기 기능**: GPS(`geolocator`), 기압계(`sensors_plus`), 카메라/앨범(`image_picker`), 로컬 알림(`flutter_local_notifications`)
- **테마**: 고전적·화려한 파란색/금장 서재 테마 (라이트/다크 모드 지원)
- **앱 아이콘**: 분홍 배경에 P자 위치 핀 (`assets/icon/app_icon.png`)

## GitHub Actions 자동 빌드 방법
1. 이 압축 파일의 모든 항목(숨김 폴더 `.github` 포함)을 GitHub 저장소 루트에 업로드합니다.
2. `main` 또는 `master` 브랜치에 push되면 자동으로 **Android Release APK**와 **iOS Unsigned IPA** 빌드가 시작됩니다.
3. 수동 실행은 GitHub 저장소의 **Actions → Build Android APK & iOS Unsigned IPA → Run workflow**를 클릭합니다.
4. 빌드 완료 후 하단 **Artifacts**에서 `jung-test-android-apk`와 `jung-test-ios-unsigned-ipa`를 다운로드합니다.
