# JAMbo — начало задачи

- Проверь, что `origin` указывает на `djPtrvch/JAMbo`, и выполни `git fetch origin refs/heads/swift:refs/remotes/origin/swift`.
- Сверь `git rev-parse origin/swift` с `git ls-remote --exit-code origin refs/heads/swift`. С одного проверенного SHA прочитай `git show <SHA>:AGENTS.md` и `git show <SHA>:HANDOFF.md`. Через GitHub API получи свежий SHA ветки `swift` и прочитай оба файла по нему.
- Следуй центральным правилам, рабочей ревизии и процедуре выдачи из этих двух файлов. Обновляй состояние задачи в центральном HANDOFF на `swift`.

[Правила](https://github.com/djPtrvch/JAMbo/blob/swift/AGENTS.md) · [Состояние проекта](https://github.com/djPtrvch/JAMbo/blob/swift/HANDOFF.md)
