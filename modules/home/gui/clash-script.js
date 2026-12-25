// 机场模板带着 mihomo 1.19 已经移除/不存在的字段，会让整份配置校验失败：
// global-client-fingerprint 报错，fallback-filter.geosite 的 gfw 在 geosite.dat 里查不到。
// geosite.dat 来自 v2fly domain-list-community，只有 geolocation-!cn / geolocation-cn / cn。
function main(config, profileName) {
  delete config["global-client-fingerprint"];

  const fallbackFilter = config.dns?.["fallback-filter"];
  if (fallbackFilter?.geosite) {
    fallbackFilter.geosite = ["geolocation-!cn"];
  }

  // 这些域名必须在自己写的规则最前面，否则被机场的 DOMAIN-KEYWORD,ai 抢先命中
  config.rules = [
    "DOMAIN-SUFFIX,qianwenai.com,DIRECT",
    "DOMAIN-SUFFIX,qianwenaiapi.com,DIRECT",
    "DOMAIN-SUFFIX,aliyuncs.com,DIRECT",
    "DOMAIN-SUFFIX,freeshare.cc.cd,DIRECT",
    "DOMAIN-SUFFIX,freesharenow.com,DIRECT",
    "DOMAIN-SUFFIX,cnet.com,DIRECT",
    "DOMAIN-SUFFIX,onrender.com,DIRECT",
    "DOMAIN-SUFFIX,apivs.si,DIRECT",
    "DOMAIN-SUFFIX,wuai.ai,DIRECT",
    "DOMAIN-SUFFIX,wuaiai.net,DIRECT",
    "DOMAIN-SUFFIX,qoder.com,DIRECT",
    "DOMAIN-SUFFIX,hf-mirror.com,DIRECT",
    ...config.rules,
  ];

  return config;
}
