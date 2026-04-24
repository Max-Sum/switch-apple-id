#!/usr/bin/osascript
use AppleScript version "2.4"
use framework "Foundation"
use framework "ApplicationServices"
use scripting additions

property serviceName : "appstore-switcher"
property appStoreProcessName : "App Store"
property savedAppleIDsRegistryAccount : "saved-apple-ids"
property registryFormatPrefix : "v1|"
property registrySeparator : "|||"
property manageAppleIDsOption : "增加、删除 Apple ID"
property supportedCommands : {"switch", "add", "delete", "manage", "help"}
property storeMenuBarItemNames : {"商店", "Store", "ストア", "스토어"}
property signInMenuItemNames : {"登录", "登入", "Sign In", "サインイン", "로그인"}
property signOutMenuItemNames : {"登出", "退出登录", "Sign Out", "サインアウト", "로그아웃"}

-- Assumptions:
-- 1. 双击启动是默认使用方式；无参数或无效参数都进入交互模式。
-- 2. 命令行模式只认这 5 个命令：switch / add / delete / manage / help。
-- 3. Apple ID 只从第 2 个参数读取，不再做额外猜测。
-- 4. 已保存 Apple ID 和密码都存 Keychain；列表注册项只使用当前 v1 文本格式。

on run argv
	my ensureAccessibilityPermission()
	set actionInfo to my parseCommandArguments(my normalizeArgv(argv))
	set actionName to item 1 of actionInfo
	set account to item 2 of actionInfo
	return my performAction(actionName, account)
end run

on performAction(actionName, account)
	if actionName is "add" then
		if account is "" then
			my addAppleID()
			return "已打开新增 Apple ID 窗口。"
		end if
		set account to my addAppleIDByValue(account)
		return "已保存 Apple ID：" & account
	end if
	
	if actionName is "delete" then
		if account is "" then
			my deleteAppleID()
			return "已打开删除 Apple ID 菜单。"
		end if
		set account to my deleteAppleIDByValue(account)
		return "已删除 Apple ID：" & account
	end if
	
	if actionName is "manage" then
		my manageAppleIDs()
		return "已打开 Apple ID 管理菜单。"
	end if
	
	if actionName is "help" then
		set helpText to my usageText()
		display dialog helpText with title "帮助" buttons {"确定"} default button "确定"
		return helpText
	end if
	
	set account to my resolveAccountForSwitch(account)
	my saveAppleID(account)
	my switchToAppleID(account)
	return "已开始切换到 Apple ID：" & account & "。如出现双重认证，请手动完成。"
end performAction

on parseCommandArguments(argv)
	if (count of argv) is 0 then return {"switch", ""}
	
	set commandName to my normalizeCommand(item 1 of argv)
	if commandName is "" then return {"switch", ""}
	
	if commandName is "manage" or commandName is "help" then return {commandName, ""}
	
	set account to ""
	if (count of argv) is greater than or equal to 2 then set account to my trimText(item 2 of argv)
	return {commandName, account}
end parseCommandArguments

on resolveAccountForSwitch(account)
	if my trimText(account) is "" then return my chooseSavedAppleID()
	return my normalizeAppleID(account)
end resolveAccountForSwitch

on chooseSavedAppleID()
	repeat
		set savedAppleIDs to my loadSavedAppleIDs()
		set choices to my buildAppleIDChoices(savedAppleIDs)
		
		if (count of savedAppleIDs) is 0 then
			set promptText to "当前还没有已保存的 Apple ID，请先增加一个。"
			set defaultChoice to manageAppleIDsOption
		else
			set promptText to "请选择一个已保存的 Apple ID，或管理 Apple ID 列表："
			set defaultChoice to item 1 of choices
		end if
		
		set picked to choose from list choices with title "切换 App Store Apple ID" with prompt promptText default items {defaultChoice} OK button name "继续" cancel button name "取消"
		if picked is false then error number -128
		
		set chosenItem to item 1 of picked
		if chosenItem is manageAppleIDsOption then
			my manageAppleIDs()
		else
			return chosenItem
		end if
	end repeat
end chooseSavedAppleID

on manageAppleIDs()
	set actions to {"增加 Apple ID", "删除 Apple ID"}
	set picked to choose from list actions with title "管理 Apple ID" with prompt "请选择要执行的操作：" default items {"增加 Apple ID"} OK button name "继续" cancel button name "返回"
	if picked is false then return
	
	set actionName to item 1 of picked
	if actionName is "增加 Apple ID" then
		my addAppleID()
	else if actionName is "删除 Apple ID" then
		my deleteAppleID()
	end if
end manageAppleIDs

on addAppleID()
	set account to my promptForInput("增加 Apple ID", "请输入 Apple ID 或邮箱：", false, "")
	my addAppleIDByValue(account)
end addAppleID

on deleteAppleID()
	set savedAppleIDs to my loadSavedAppleIDs()
	if (count of savedAppleIDs) is 0 then
		display dialog "当前没有可删除的 Apple ID。" with title "管理 Apple ID" buttons {"确定"} default button "确定"
		return
	end if
	
	set picked to choose from list savedAppleIDs with title "删除 Apple ID" with prompt "请选择要删除的 Apple ID：" OK button name "删除" cancel button name "取消"
	if picked is false then return
	
	my deleteAppleIDByValue(item 1 of picked)
end deleteAppleID

on addAppleIDByValue(rawAppleID)
	set account to my normalizeAppleID(rawAppleID)
	set pwd to my promptPasswordForAccount(account)
	my saveAppleID(account)
	my upsertGenericPassword(serviceName, my passwordKeyForAccount(account), pwd)
	return account
end addAppleIDByValue

on deleteAppleIDByValue(rawAppleID)
	set account to my normalizeAppleID(rawAppleID)
	set savedAppleIDs to my loadSavedAppleIDs()
	if my listContains(savedAppleIDs, account) is false then error "未找到 Apple ID：" & account
	my removeAppleID(account)
	my deleteGenericPasswordIfExists(serviceName, my passwordKeyForAccount(account))
	return account
end deleteAppleIDByValue

on switchToAppleID(account)
	set pwd to my ensurePasswordForAccount(account)
	
	tell application "App Store" to activate
	
	tell application "System Events"
		tell application process appStoreProcessName
			set frontmost to true
		end tell
	end tell
	
	my waitForAppStoreWindow()
	my dismissExistingLoginSheet()
	set clickedAuthActionName to my clickCurrentStoreAuthActionItem()
	if my textMatchesAny(clickedAuthActionName, signOutMenuItemNames) then
		my waitForStoreAuthActionItemNamed(signInMenuItemNames)
		my dismissExistingLoginSheet()
		my clickStoreAuthActionItemNamed(signInMenuItemNames)
	end if
	
	my waitForLoginForm()
	my fillFirstStep(account)
	my waitForSecondStepReady(account)
	my fillSecondStep(account, pwd)
end switchToAppleID

on saveAppleID(account)
	set savedAppleIDs to my loadSavedAppleIDs()
	if my listContains(savedAppleIDs, account) is false then
		set end of savedAppleIDs to account
		my saveSavedAppleIDs(savedAppleIDs)
	end if
end saveAppleID

on removeAppleID(account)
	set savedAppleIDs to my loadSavedAppleIDs()
	set newAppleIDs to {}
	repeat with existingAccount in savedAppleIDs
		if (contents of existingAccount) is not account then set end of newAppleIDs to contents of existingAccount
	end repeat
	my saveSavedAppleIDs(newAppleIDs)
end removeAppleID

on loadSavedAppleIDs()
	set registryContent to my readFromKeychainOrEmpty(serviceName, savedAppleIDsRegistryAccount)
	if registryContent is "" then return {}
	return my deserializeSavedAppleIDs(registryContent)
end loadSavedAppleIDs

on saveSavedAppleIDs(appleIDs)
	if (count of appleIDs) is 0 then
		my deleteGenericPasswordIfExists(serviceName, savedAppleIDsRegistryAccount)
		return
	end if
	my upsertGenericPassword(serviceName, savedAppleIDsRegistryAccount, my serializeSavedAppleIDs(appleIDs))
end saveSavedAppleIDs

on normalizeArgv(rawArgv)
	try
		if rawArgv is missing value then return {}
	end try
	
	try
		set normalizedArgv to {}
		repeat with rawArg in rawArgv
			try
				if rawArg is not missing value then set end of normalizedArgv to (rawArg as text)
			end try
		end repeat
		return normalizedArgv
	end try
	
	try
		return {rawArgv as text}
	on error
		return {}
	end try
end normalizeArgv

on normalizeCommand(rawCommand)
	set commandText to my lowerText(my trimText(rawCommand))
	if commandText is in supportedCommands then return commandText
	return ""
end normalizeCommand

on lowerText(rawText)
	if rawText is "" then return ""
	return do shell script "/bin/echo " & quoted form of rawText & " | /usr/bin/tr '[:upper:]' '[:lower:]'"
end lowerText

on normalizeAppleID(rawAppleID)
	set account to my trimText(rawAppleID)
	if account is "" then error "Apple ID 不能为空。"
	return account
end normalizeAppleID

on ensureAccessibilityPermission()
	set promptOptions to current application's NSMutableDictionary's alloc()'s init()
	promptOptions's setObject:true forKey:(current application's kAXTrustedCheckOptionPrompt)
	set isTrusted to (current application's AXIsProcessTrustedWithOptions(promptOptions)) as boolean
	if isTrusted is false then
		try
			do shell script "/usr/bin/open 'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility'"
		end try
		error "当前没有“辅助功能”权限，已尝试打开系统设置。请允许当前程序后重新运行。"
	end if
end ensureAccessibilityPermission

on buildAppleIDChoices(savedAppleIDs)
	set choices to {}
	repeat with appleID in savedAppleIDs
		set end of choices to contents of appleID
	end repeat
	set end of choices to manageAppleIDsOption
	return choices
end buildAppleIDChoices

on serializeSavedAppleIDs(appleIDs)
	return registryFormatPrefix & my joinWithDelimiter(appleIDs, registrySeparator)
end serializeSavedAppleIDs

on deserializeSavedAppleIDs(registryContent)
	set normalizedContent to my normalizeRegistryContent(registryContent)
	if normalizedContent is "" then return {}
	
	if normalizedContent starts with registryFormatPrefix then
		set payloadText to text ((length of registryFormatPrefix) + 1) thru -1 of normalizedContent
		if payloadText is "" then return {}
		return my normalizeUniqueAppleIDs(my splitText(payloadText, registrySeparator))
	end if
	
	return {}
end deserializeSavedAppleIDs

on normalizeRegistryContent(registryContent)
	set normalizedContent to my trimText(registryContent)
	if normalizedContent is "" then return ""
	return normalizedContent
end normalizeRegistryContent

on usageText()
	return "用法：" & linefeed & ¬
		"1. 直接双击运行：弹出 Apple ID 选择菜单" & linefeed & ¬
		"2. 命令模式：<binary> <command> [apple_id]" & linefeed & ¬
		"可用命令：" & linefeed & ¬
		"  switch [apple_id]  切换到指定 Apple ID；不传则弹出选择菜单" & linefeed & ¬
		"  add [apple_id]     增加 Apple ID；不传则弹出输入框" & linefeed & ¬
		"  delete [apple_id]  删除 Apple ID；不传则弹出删除菜单" & linefeed & ¬
		"  manage             打开 Apple ID 管理菜单" & linefeed & ¬
		"  help               显示这份帮助"
end usageText

on normalizeUniqueAppleIDs(rawItems)
	set appleIDs to {}
	repeat with rawItem in rawItems
		set account to my trimText(contents of rawItem)
		if account is not "" and my listContains(appleIDs, account) is false then set end of appleIDs to account
	end repeat
	return appleIDs
end normalizeUniqueAppleIDs

on listContains(theList, targetValue)
	repeat with currentValue in theList
		if (contents of currentValue) is targetValue then return true
	end repeat
	return false
end listContains

on joinWithDelimiter(theList, delimiterText)
	set joinedText to ""
	repeat with idx from 1 to count of theList
		set joinedText to joinedText & item idx of theList
		if idx is less than count of theList then set joinedText to joinedText & delimiterText
	end repeat
	return joinedText
end joinWithDelimiter

on splitText(theText, delimiterText)
	set originalDelimiters to AppleScript's text item delimiters
	set AppleScript's text item delimiters to delimiterText
	set textItemsList to text items of theText
	set AppleScript's text item delimiters to originalDelimiters
	return textItemsList
end splitText

on passwordKeyForAccount(account)
	return "appleid-password::" & account
end passwordKeyForAccount

on ensurePasswordForAccount(account)
	set passwordKey to my passwordKeyForAccount(account)
	set pwd to my readFromKeychainOrEmpty(serviceName, passwordKey)
	if pwd is not "" then return pwd
	set pwd to my promptPasswordForAccount(account)
	my upsertGenericPassword(serviceName, passwordKey, pwd)
	return pwd
end ensurePasswordForAccount

on promptPasswordForAccount(account)
	set pwd to my promptForInput("设置 Apple ID 密码", "请输入 " & account & " 的密码：", true, "")
	if pwd is "" then error "Apple ID 密码不能为空。"
	return pwd
end promptPasswordForAccount

on trimText(theText)
	set x to theText as text
	repeat while x is not "" and (x begins with space or x begins with tab or x begins with return or x begins with linefeed)
		set x to text 2 thru -1 of x
	end repeat
	repeat while x is not "" and (x ends with space or x ends with tab or x ends with return or x ends with linefeed)
		set x to text 1 thru -2 of x
	end repeat
	return x
end trimText

on promptForInput(dialogTitle, dialogMessage, hiddenAnswer, defaultValue)
	if hiddenAnswer then
		display dialog dialogMessage default answer defaultValue with title dialogTitle buttons {"取消", "确定"} default button "确定" with hidden answer
	else
		display dialog dialogMessage default answer defaultValue with title dialogTitle buttons {"取消", "确定"} default button "确定"
	end if
	return text returned of result
end promptForInput

on readFromKeychainOrEmpty(theService, theAccount)
	try
		return do shell script "/usr/bin/security find-generic-password -s " & quoted form of theService & " -a " & quoted form of theAccount & " -w"
	on error
		return ""
	end try
end readFromKeychainOrEmpty

on upsertGenericPassword(theService, theAccount, theSecret)
	try
		do shell script "/usr/bin/security delete-generic-password -s " & quoted form of theService & " -a " & quoted form of theAccount
	end try
	do shell script "/usr/bin/security add-generic-password -U -s " & quoted form of theService & " -a " & quoted form of theAccount & " -w " & quoted form of theSecret
end upsertGenericPassword

on deleteGenericPasswordIfExists(theService, theAccount)
	try
		do shell script "/usr/bin/security delete-generic-password -s " & quoted form of theService & " -a " & quoted form of theAccount
	end try
end deleteGenericPasswordIfExists

on waitForAppStoreWindow()
	tell application "System Events"
		tell application process appStoreProcessName
			repeat 20 times
				if (count of windows) > 0 then return true
				delay 0.3
			end repeat
		end tell
	end tell
	error "未找到 App Store 窗口。"
end waitForAppStoreWindow

on waitForStoreAuthActionItemNamed(targetNames)
	repeat 40 times
		try
			if my storeAuthActionItemNamed(targetNames) is not missing value then return true
		end try
		delay 0.25
	end repeat
	error "未找到目标认证菜单项。"
end waitForStoreAuthActionItemNamed

on clickStoreAuthActionItemNamed(targetNames)
	tell application "System Events"
		tell application process appStoreProcessName
			set authActionItem to my storeAuthActionItemNamed(targetNames)
			if authActionItem is missing value then error "未找到目标认证菜单项。"
			click authActionItem
		end tell
	end tell
end clickStoreAuthActionItemNamed

on clickCurrentStoreAuthActionItem()
	tell application "System Events"
		tell application process appStoreProcessName
			set authActionItem to my storeAuthActionItem()
			set authActionName to name of authActionItem as text
			click authActionItem
			return authActionName
		end tell
	end tell
end clickCurrentStoreAuthActionItem

on storeAuthActionItem()
	set authActionItem to my storeAuthActionItemNamed(signOutMenuItemNames)
	if authActionItem is not missing value then return authActionItem
	
	set authActionItem to my storeAuthActionItemNamed(signInMenuItemNames)
	if authActionItem is not missing value then return authActionItem
	
	error "未找到可用的登录或登出菜单项。"
end storeAuthActionItem

on storeAuthActionItemNamed(targetNames)
	tell application "System Events"
		tell application process appStoreProcessName
			set authMenuIndex to my authMenuBarItemIndex()
			if authMenuIndex is 0 then return missing value
			return my firstMenuItemNamed(authMenuIndex, targetNames)
		end tell
	end tell
end storeAuthActionItemNamed

on authMenuBarItemIndex()
	tell application "System Events"
		tell application process appStoreProcessName
			set menuBarItemCount to count of menu bar items of menu bar 1
			repeat with idx from 1 to menuBarItemCount
				try
					set itemName to name of menu bar item idx of menu bar 1 as text
					if my textMatchesAny(itemName, storeMenuBarItemNames) then return idx
				end try
			end repeat
		end tell
	end tell
	error "未找到商店菜单。"
end authMenuBarItemIndex

on firstMenuItemNamed(menuBarItemIndex, targetNames)
	tell application "System Events"
		tell application process appStoreProcessName
			set menuItemsList to menu items of menu 1 of menu bar item menuBarItemIndex of menu bar 1
			repeat with currentItem in menuItemsList
				if my menuItemMatchesAny(contents of currentItem, targetNames) then return contents of currentItem
			end repeat
		end tell
	end tell
	return missing value
end firstMenuItemNamed

on menuItemMatchesAny(theMenuItem, targetNames)
	tell application "System Events"
		try
			set itemName to name of theMenuItem
			if itemName is missing value then return false
			return my textMatchesAny(itemName as text, targetNames)
		on error
			return false
		end try
	end tell
end menuItemMatchesAny

on textMatchesAny(theText, targetNames)
	set normalizedText to my trimText(theText)
	if normalizedText is "" then return false
	repeat with targetName in targetNames
		if normalizedText is (contents of targetName) then return true
	end repeat
	return false
end textMatchesAny

on dismissExistingLoginSheet()
	repeat 3 times
		try
			if my loginFormExists() is false then exit repeat
			tell application "System Events" to key code 53
			delay 0.6
		on error
			exit repeat
		end try
	end repeat
end dismissExistingLoginSheet

on waitForLoginForm()
	repeat 80 times
		try
			if my loginFormExists() then return true
		end try
		delay 0.25
	end repeat
	error "登录窗口没有出现。"
end waitForLoginForm

on waitForSecondStepReady(account)
	repeat 80 times
		try
			if my loginFormExists() then
				tell application "System Events"
					tell application process appStoreProcessName
						set loginForm to my currentLoginForm()
						set accountFieldValue to value of text field 2 of loginForm as text
						if accountFieldValue is account then return true
					end tell
				end tell
			end if
		end try
		delay 0.25
	end repeat
	error "密码输入步骤没有准备好。"
end waitForSecondStepReady

on loginFormExists()
	tell application "System Events"
		tell application process appStoreProcessName
			return (count of sheets of window 1) > 0 and (count of sheets of sheet 1 of window 1) > 0
		end tell
	end tell
end loginFormExists

on fillFirstStep(account)
	tell application "System Events"
		tell application process appStoreProcessName
			set value of text field 1 of my currentLoginForm() to account
			keystroke return
			return
		end tell
	end tell
	error "无法填写 Apple ID 输入框。"
end fillFirstStep

on fillSecondStep(account, pwd)
	tell application "System Events"
		tell application process appStoreProcessName
			set value of text field 2 of my currentLoginForm() to account
			set value of text field 1 of my currentLoginForm() to pwd
			keystroke return
			return
		end tell
	end tell
	error "无法填写密码输入框。"
end fillSecondStep

on currentLoginForm()
	tell application "System Events"
		tell application process appStoreProcessName
			return sheet 1 of sheet 1 of window 1
		end tell
	end tell
end currentLoginForm
