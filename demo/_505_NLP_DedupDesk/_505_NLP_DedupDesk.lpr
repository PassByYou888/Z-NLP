program _505_NLP_DedupDesk;

{
  NLP demo 505 - dedup desk.  Lazarus/FPC port of the Delphi VCL project.

  The program opens the evidence log, installs the crash logger, streams the
  window from _505_DedupForm.lfm and hands control to the form.  All workflow
  lives in the form and in _505_DedupCore.

  Command line (same switches as the Delphi build):
    --selftest        build benchmark, cluster, sweep, export; writes
                      selftest.txt / dedup.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     build, cluster, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _505_DedupForm,
  NLPDemo.Kit;

var
  AppForm: TDedupForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 505 DedupDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TDedupForm, AppForm);
  try
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Halt(1);
      end;
  end;
  EvidenceFinish;
end.
