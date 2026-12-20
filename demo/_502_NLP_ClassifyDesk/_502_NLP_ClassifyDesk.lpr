program _502_NLP_ClassifyDesk;

{
  NLP demo 502 - classify desk.  Lazarus/FPC port of the Delphi VCL project.

  The program opens the evidence log, installs the crash logger, streams the
  window from _502_ClassifyForm.lfm and hands control to the form.  All workflow
  lives in the form and in _502_ClassifyCore.

  Command line (same switches as the Delphi build):
    --selftest        drive the model, write selftest.txt / classify.csv /
                      preview.png / screen.png, exit non-zero on a failed check
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     show the window, capture it, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _502_ClassifyForm,
  NLPDemo.Kit;

var
  AppForm: TClassifyForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 502 ClassifyDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TClassifyForm, AppForm);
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
