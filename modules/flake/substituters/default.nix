# 纯函数，不是 flake-parts 模块：modules/flake 顶层的 .nix 会被 flake.nix 自动导入，
# 故放在子目录里避开自动接线，由 checks.nix 显式 import。
#
# flake.nix 的 nixConfig.substituters 只能是字面量（Nix 不接受 import 出来的值），
# 无法与 config.nixSubstituters 共用一份数据，故只能回头校验文本：把 flake.nix 里
# 该块逐行抠出来比对。
#
# 两种形态都要认：nixfmt 对 ≥2 项必展开成一行一项；单项保留原形态（内联仍内联、
# 展开仍展开），故块首行可能自带 "]"——镜像链缩到只剩一条且原本就写成内联时即如此。
#
# URL 按引号切段取奇数位，不依赖量词贪婪性（一行里多个 URL 才不会只取最后一个）。
# 每行先按 # 截断：行尾与整行注释里的字面量不参与比较，否则注释里写的
# 「旧地址 "https://…"」会被算成一项，凭空多出一个缺口。块定位同样在截断后的行上做，
# 于是 inline/stop 的判定不受注释影响，门禁不会随注释措辞漂移。
{ lib, self }:
let
  parse =
    text:
    let
      # 缓存 URL 不带片段，按 # 截断即可；splitString 恒返回非空列表，head 安全
      code = l: lib.head (lib.splitString "#" l);
      lines = map code (lib.splitString "\n" text);
      idx = lib.range 0 (builtins.length lines - 1);
      at = i: builtins.elemAt lines i;
      # 块首行须以 "substituters = [" 开头（比较前 trim，缩进不限）：extra-substituters
      # 与注释行都不会命中
      canonical = i: lib.hasPrefix "substituters = [" (lib.trim (at i));
      start = lib.findFirst canonical null idx;
      inline = start != null && lib.hasSuffix "];" (lib.trim (at start));
      # 块尾是 "      ];"：块内"trim 后以 ] 开头"的行只可能是块尾——URL 行以引号
      # 开头，即便带 IPv6 字面量（https://[fd00::1]/）其 ] 也在行中不在行首
      stop = lib.findFirst (i: start != null && i > start && lib.trim (at i) == "];") null idx;
      rows =
        if start == null then
          [ ]
        else if inline then
          [ (at start) ]
        else if stop == null then
          [ ]
        else
          lib.take (stop - start - 1) (lib.drop (start + 1) lines);
      urlsOfLine =
        l:
        let
          parts = lib.splitString "\"" l;
        in
        map (i: builtins.elemAt parts i) (
          lib.filter (i: builtins.bitAnd i 1 == 1) (lib.range 0 (builtins.length parts - 1))
        );
    in
    {
      # 块是否定位到：与"定位到但为空"分开，否则空列表会被误诊成"没定位到"
      found = inline || stop != null;
      # 有"像 substituters 块但不是 nixfmt 规范形态"的行（] 换行、substituters =[
      # 之类）：与"根本没有块"分开诊断——否则只会被告知"没定位到"而不知道该 nix fmt。
      # 解析器只承诺认 nixfmt 规范输出，不猜任意手写形态。
      malformed =
        (start != null && !inline && stop == null)
        || lib.any (
          i: !canonical i && builtins.match "substituters[[:space:]]*=.*" (lib.trim (at i)) != null
        ) idx;
      urls = lib.concatMap urlsOfLine rows;
    };

  parsed = parse (builtins.readFile "${self}/flake.nix");

  # 锁定实际用到的格式；两种形态得走同一个解析器，不能靠当前 flake 恰好只有多行块。
  # 每条用例同时钉住 found/malformed/urls，让门禁的四种诊断分支都不靠"碰巧"正确。
  parserGaps =
    let
      url = "https://cache.nixos.org/";
      present = urls: {
        found = true;
        malformed = false;
        inherit urls;
      };
      expect =
        {
          label,
          text,
          want,
        }:
        lib.optional (parse text != want) "substituters 解析器${label}";
    in
    expect {
      label = "未识别内联单项";
      text = ''substituters = [ "${url}" ]; # "]"'';
      want = present [ url ];
    }
    ++ expect {
      label = "未按顺序读取多行列表";
      text = ''
        substituters = [
          "https://[fd00::1]/" # "https://old.invalid/"
          "${url}"
        ];
      '';
      want = present [
        "https://[fd00::1]/"
        url
      ];
    }
    ++ expect {
      label = "未区分空列表与缺失的块";
      text = "substituters = [ ];";
      want = present [ ];
    }
    ++ expect {
      label = "未识别缺失的块";
      text = "";
      want = {
        found = false;
        malformed = false;
        urls = [ ];
      };
    }
    ++ expect {
      label = "未把缺块尾的块首判成 malformed";
      text = "substituters = [\n  \"${url}\"\n";
      want = {
        found = false;
        malformed = true;
        urls = [ ];
      };
    }
    ++ expect {
      label = "未把缺空格的 \"substituters =[\" 判成 malformed";
      text = "substituters =[\n  \"${url}\"\n];";
      want = {
        found = false;
        malformed = true;
        urls = [ ];
      };
    };
in
{
  inherit parsed parserGaps;
}
