# Кошелёк (iOS): карта + NFC + СБП (ЮKassa) — плоская версия, без папок

Файлы: 5 × .swift (приложение), project.yml (XcodeGen), icon.png (иконка 1024×1024),
server.js (бэкенд, Node 18+), build-ipa.yml (сборка IPA).

1. Бэкенд: SHOP_ID=... SECRET_KEY=... RETURN_URL=https://... node server.js
   Адрес впиши в project.yml → BACKEND_URL.
2. Залей все файлы в корень репозитория GitHub. Файл build-ipa.yml должен лежать как
   .github/workflows/build-ipa.yml (GitHub требует именно этот путь) — создай его через
   Add file → Create new file и вставь содержимое.
3. Actions → Build IPA → Run workflow → скачай Wallet-unsigned.ipa и подпиши своим сертификатом
   (нужна capability «NFC Tag Reading», платный аккаунт разработчика).
Каталог иконок (Assets.xcassets) создаётся автоматически при сборке из icon.png.
