-- 真实风格样例：中文标识符、函数、分支、循环和定义块
global max目录 = "素材库"
fn 计算 宽 高:2 =
(
	local 面积 = 宽 * 高
	if 面积 > 100 then
	( return 面积 )
	else
	( return ( 面积 / 2 ) )
)
macroScript 示例 category:"Test"
(
	local version = 1
	fn init = ( print version )
)
fn 格式化 x =
(
	case x of
	(
		1: "a"
		2: "b"
	)
)
local arr = #(1, 2, 3)
local bits = #{1..3}
local p = [1, 2, 3]
local s = "hello"
for i in 1 to 3 do
( print i )
