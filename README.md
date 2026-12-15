# JAMbo
JAMbo — groovebox для iPad. Нативное приложение Swift Playgrounds находится в [ios/JAMbo.swiftpm](ios/JAMbo.swiftpm). Правила проекта — в [AGENTS.md](AGENTS.md), состояние разработки — в [HANDOFF.md](HANDOFF.md). Ниже — сведения о замороженном веб-прототипе (TypeScript + Vite).

## Запуск
```
npm install
npm run dev      # локальный сервер (--host, можно открыть с iPad в той же сети)
npm run build    # сборка в dist/
```

## GitHub Pages
Workflow `.github/workflows/pages.yml` при пуше в `main` или `stage-1` собирает проект и кладёт `dist` в ветку `gh-pages`.
Один раз в настройках репозитория: Settings → Pages → Source: **Deploy from a branch**, Branch: **gh-pages** / **(root)**.
Адрес: https://djptrvch.github.io/JAMbo/
