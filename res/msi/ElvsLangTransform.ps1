# elvs: build one MSI for English and German.
# $Base (en-US) gets the German differences as an embedded transform named 1031
# (the _Storages substorage Windows Installer looks for) and the summary template
# lists 1033,1031, so a German Windows applies the transform by itself.
# Same technique as the SDK samples WiGenXfm.vbs, WiSubStg.vbs and WiLangId.vbs,
# done through msi.dll directly because MsiDb.exe silently added no storage.
param(
    [Parameter(Mandatory)] [string] $Base,
    [Parameter(Mandatory)] [string] $German,
    [Parameter(Mandatory)] [string] $Template
)
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ElvsMsi {
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiOpenDatabaseW")]
    public static extern uint OpenDatabase(string path, IntPtr persist, out IntPtr db);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiDatabaseGenerateTransformW")]
    public static extern uint GenerateTransform(IntPtr db, IntPtr dbRef, string transformFile, int reserved1, int reserved2);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiCreateTransformSummaryInfoW")]
    public static extern uint CreateTransformSummaryInfo(IntPtr db, IntPtr dbRef, string transformFile, int errorConditions, int validation);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiDatabaseOpenViewW")]
    public static extern uint OpenView(IntPtr db, string query, out IntPtr view);
    [DllImport("msi.dll", EntryPoint = "MsiViewExecute")]
    public static extern uint ViewExecute(IntPtr view, IntPtr record);
    [DllImport("msi.dll", EntryPoint = "MsiViewFetch")]
    public static extern uint ViewFetch(IntPtr view, out IntPtr record);
    [DllImport("msi.dll", EntryPoint = "MsiViewModify")]
    public static extern uint ViewModify(IntPtr view, int mode, IntPtr record);
    [DllImport("msi.dll", EntryPoint = "MsiViewClose")]
    public static extern uint ViewClose(IntPtr view);
    [DllImport("msi.dll", EntryPoint = "MsiCreateRecord")]
    public static extern IntPtr CreateRecord(uint count);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiRecordSetStringW")]
    public static extern uint RecordSetString(IntPtr record, uint field, string value);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiRecordSetStreamW")]
    public static extern uint RecordSetStream(IntPtr record, uint field, string filePath);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiRecordGetStringW")]
    public static extern uint RecordGetString(IntPtr record, uint field, System.Text.StringBuilder value, ref uint size);
    [DllImport("msi.dll", EntryPoint = "MsiDatabaseCommit")]
    public static extern uint Commit(IntPtr db);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiGetSummaryInformationW")]
    public static extern uint GetSummaryInformation(IntPtr db, string path, uint updateCount, out IntPtr summary);
    [DllImport("msi.dll", CharSet = CharSet.Unicode, EntryPoint = "MsiSummaryInfoSetPropertyW")]
    public static extern uint SummaryInfoSetProperty(IntPtr summary, uint property, uint dataType, int intValue, IntPtr fileTime, string value);
    [DllImport("msi.dll", EntryPoint = "MsiSummaryInfoPersist")]
    public static extern uint SummaryInfoPersist(IntPtr summary);
    [DllImport("msi.dll", EntryPoint = "MsiCloseHandle")]
    public static extern uint CloseHandle(IntPtr handle);
}
'@

function Check([uint32] $rc, [string] $what) {
    if ($rc -ne 0) { throw "$what failed with $rc" }
}

$readOnly = [IntPtr]::Zero
$transact = [IntPtr]1
$xfm = Join-Path ([IO.Path]::GetTempPath()) "elvs-1031.mst"
if (Test-Path $xfm) { Remove-Item $xfm -Force }

# 1. transform base -> German
$dbBase = [IntPtr]::Zero; $dbDe = [IntPtr]::Zero
Check ([ElvsMsi]::OpenDatabase($Base, $readOnly, [ref] $dbBase)) "open base"
Check ([ElvsMsi]::OpenDatabase($German, $readOnly, [ref] $dbDe)) "open German"
Check ([ElvsMsi]::GenerateTransform($dbDe, $dbBase, $xfm, 0, 0)) "generate transform"
Check ([ElvsMsi]::CreateTransformSummaryInfo($dbDe, $dbBase, $xfm, 0, 0)) "transform summary info"
[void][ElvsMsi]::CloseHandle($dbDe); [void][ElvsMsi]::CloseHandle($dbBase)
Write-Output ("transform: {0} bytes" -f (Get-Item $xfm).Length)

# 2. embed it as substorage 1031
$db = [IntPtr]::Zero; $view = [IntPtr]::Zero
Check ([ElvsMsi]::OpenDatabase($Base, $transact, [ref] $db)) "open base for writing"
Check ([ElvsMsi]::OpenView($db, 'SELECT `Name`,`Data` FROM `_Storages`', [ref] $view)) "open _Storages"
Check ([ElvsMsi]::ViewExecute($view, [IntPtr]::Zero)) "execute _Storages"
$rec = [ElvsMsi]::CreateRecord(2)
Check ([ElvsMsi]::RecordSetString($rec, 1, "1031")) "set storage name"
Check ([ElvsMsi]::RecordSetStream($rec, 2, $xfm)) "set storage data"
Check ([ElvsMsi]::ViewModify($view, 1, $rec)) "insert storage"
[void][ElvsMsi]::CloseHandle($rec); [void][ElvsMsi]::ViewClose($view); [void][ElvsMsi]::CloseHandle($view)

# 3. summary template
$si = [IntPtr]::Zero
Check ([ElvsMsi]::GetSummaryInformation($db, $null, 1, [ref] $si)) "open summary"
Check ([ElvsMsi]::SummaryInfoSetProperty($si, 7, 30, 0, [IntPtr]::Zero, $Template)) "set template"
Check ([ElvsMsi]::SummaryInfoPersist($si)) "persist summary"
[void][ElvsMsi]::CloseHandle($si)
Check ([ElvsMsi]::Commit($db)) "commit"
[void][ElvsMsi]::CloseHandle($db)

# 4. verify from a fresh handle
Check ([ElvsMsi]::OpenDatabase($Base, $readOnly, [ref] $db)) "reopen"
Check ([ElvsMsi]::OpenView($db, 'SELECT `Name` FROM `_Storages`', [ref] $view)) "open _Storages again"
Check ([ElvsMsi]::ViewExecute($view, [IntPtr]::Zero)) "execute _Storages again"
$names = @()
while ($true) {
    $r = [IntPtr]::Zero
    if ([ElvsMsi]::ViewFetch($view, [ref] $r) -ne 0) { break }
    $size = [uint32]64; $sb = New-Object System.Text.StringBuilder 64
    [void][ElvsMsi]::RecordGetString($r, 1, $sb, [ref] $size)
    $names += $sb.ToString()
    [void][ElvsMsi]::CloseHandle($r)
}
[void][ElvsMsi]::ViewClose($view); [void][ElvsMsi]::CloseHandle($view); [void][ElvsMsi]::CloseHandle($db)
Write-Output ("embedded storages: " + ($names -join ','))
if ($names -notcontains '1031') { throw "storage 1031 missing after commit" }
