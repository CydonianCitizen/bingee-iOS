from pathlib import Path
p=Path('BingeeTests/TMDBClientTests.swift')
s=p.read_text().replace('TMDBClient(session: transportErrorSession)','TMDBClient(session: transportErrorSession, baseURL: URL(string:"https://cancel.invalid/3")!)').replace('hitCount.withLock { $0 += 1 }','''print("401 handler", request.url!.host!, "task", request.url!.path)
            if request.url!.host == "cancel.invalid" { print(Thread.callStackSymbols) }
            hitCount.withLock { $0 += 1 }''').replace('try await preCancelled.value','try await preCancelled.value').replace('let preCancelled = Task','print("starting preCancelled")\n        let preCancelled = Task').replace('guard let handler = Self','print("start", request.url!.host!, task?.taskIdentifier ?? -1)\n            guard let handler = Self')
p.write_text(s)
p=next(Path('Bingee').rglob('KeychainTokenStore.swift'))
import re
p.write_text(re.sub(r'let (\w+) = SecItem(\w+).*',r'\g<0>\n        print("security",account,"\2",\1)',p.read_text()))
