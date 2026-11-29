extends Logger
## 引擎日志记录器：把引擎报的错（SCRIPT ERROR、ERROR）记到 errors 里。
## 引擎报错不会让程序退出码变成非 0，所以测试运行器（tests/run_tests.gd）装上它，
## 在每个测试前后数一数：多了错误，就把这个测试判为失败。
## 用法见 tests/run_tests.gd 和 tests/support/test_runner.gd。

## 每条错误的 "文件:行号 错误码 原因"
var errors: Array[String] = []


## 引擎每报一个错调一次
func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	var where := file.get_file() if file.contains("/") else file
	errors.append("%s:%d  %s%s" % [where, line, code, "  " + rationale if rationale != "" else ""])


## 普通打印。不记，引擎自己会输出
func _log_message(_message: String, _error: bool) -> void:
	pass
