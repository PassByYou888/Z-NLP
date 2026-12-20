program _504_NLP_TriageDesk;

{
  NLP demo 504 - triage desk.  Lazarus/FPC port of the Delphi VCL project.

  The program opens the evidence log, installs the crash logger, streams the
  window from _504_TriageForm.lfm and hands control to the form.  All workflow
  lives in the form and in _504_TriageCore.

  Command line (same switches as the Delphi build):
    --selftest        train, sample, batch, export; writes selftest.txt /
                      triage.csv / preview.png / screen.png, non-zero on failure
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     train, triage, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _504_TriageForm,
  NLPDemo.Kit;

var
  AppForm: TTriageForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 504 TriageDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TTriageForm, AppForm);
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
