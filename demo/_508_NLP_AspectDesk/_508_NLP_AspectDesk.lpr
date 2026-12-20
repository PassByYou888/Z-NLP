program _508_NLP_AspectDesk;

{
  NLP demo 508 - aspect sentiment desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_508_NLP_AspectDesk.

  The program opens the evidence log, installs the crash logger, streams the
  window from _508_AspectForm.lfm and hands control to the form.  All workflow
  lives in the form and in _508_AspectCore.

  Command line (same switches as the Delphi build):
    --selftest        generate, score, scan the real inquiries, export; writes
                      selftest.txt / aspect.csv / review.csv / preview.png /
                      screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --shot=<file>     generate, score, capture the window, exit
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _508_AspectForm,
  NLPDemo.Kit;

var
  AppForm: TAspectForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 508 AspectDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TAspectForm, AppForm);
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
