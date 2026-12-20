program _509_NLP_CleanDesk;

{
  NLP demo 509 - text cleanup desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_509_NLP_CleanDesk.

  The program opens the evidence log, installs the crash logger, streams the
  window from _509_CleanForm.lfm and hands control to the form.  All workflow
  lives in the form and in _509_CleanCore.

  Command line (same switches as the Delphi build):
    --selftest        generate, clean, probe every rule, export; writes
                      selftest.txt / clean.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     generate, clean, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _509_CleanForm,
  NLPDemo.Kit;

var
  AppForm: TCleanForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 509 CleanDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TCleanForm, AppForm);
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
