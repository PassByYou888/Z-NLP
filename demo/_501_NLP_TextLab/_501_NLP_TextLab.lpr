program _501_NLP_TextLab;

{
  NLP demo 501 - text lab.  Lazarus/FPC port of the Delphi VCL project.

  The program does three things and nothing else: open the evidence log, let
  the form loader build the window from _501_TextLabForm.lfm, and hand control
  to the form.  All workflow lives in the form and in _501_TextLabCore.

  Command line (same switches as the Delphi build):
    --selftest        drive the window, write selftest.txt / result.csv /
                      screen.png, exit non-zero if a check failed
    --shot=<file>     show the window, capture it, exit

  Files: everything is written next to the exe, prefixed with the exe name.
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils, Dialogs,
  _501_TextLabForm,
  NLPDemo.Kit;

var
  AppForm: TTextLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 501 TextLab';

  EvidenceBegin;
  Application.CreateForm(TTextLabForm, AppForm);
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
