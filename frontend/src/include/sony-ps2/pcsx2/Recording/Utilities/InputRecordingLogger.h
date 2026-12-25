
#pragma once

#include <memory>
#include <string>
#include <vector>

namespace InputRec
{
	void log(const std::string& log, const float duration);
	void consoleLog(const std::string& log);
	void consoleMultiLog(const std::vector<std::string>& logs);
}
