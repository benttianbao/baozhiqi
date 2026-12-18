# 仅生成开发机样表，不连接设备。使用 PowerShell 7。
$ErrorActionPreference = 'Stop'
$folder = Join-Path (Split-Path -Parent $PSScriptRoot) 'app/build/device-checks/csv-fixtures'
New-Item -ItemType Directory -Path $folder -Force | Out-Null
[Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)
$rows = @(
    '商品名称,分类,条码,生产日期,到期日期,数量,单位,自定义列,备注',
    '样表牛奶,饮料,0012,2028/2/29,2028-03-05,1.25,盒,测试供应商,"冷藏,先喝""鲜奶"""',
    '样表零库存,食品,0023,2027年3月1日,2027-05-01,0,袋,测试供应商,零库存归档',
    '样表错误日期,食品,0034,2027-02-29,2027-05-01,1,件,测试供应商,日期无效',
    '样表错误数量,食品,0045,2027-01-01,2027-05-01,-2,件,测试供应商,负数'
)
$text = ($rows -join "`r`n") + "`r`n"
$encodings = @{ 'utf8' = [Text.UTF8Encoding]::new($true,$true); 'gbk' = [Text.Encoding]::GetEncoding(936) }
foreach ($key in $encodings.Keys) {
    $file = Join-Path $folder "inventory-$key.csv"
    $encoding = $encodings[$key]
    [IO.File]::WriteAllText($file,$text,$encoding)
    if ([IO.File]::ReadAllText($file,$encoding) -cne $text) { throw "样表回读失败 $key" }
    Write-Output "PASS inventory-$key.csv"
}
