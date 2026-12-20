program _529_NLP_QaDesk;

{
  NLP demo 529 - service quality desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_529_NLP_QaDesk.

  Twelve call-centre sessions are scored against seven hard rules whose weights
  add up to a hundred; points are only ever taken away.  The desk shows, per
  session, which rules passed, which failed, the phrase that tripped each rule,
  and the single most valuable thing to change first.

  Command line:
    --selftest        score everything, check, capture, exit
    --clicks          press every button, select a session, capture
    --resize          shrink to 980x620, capture (proves no row is clipped)
    --shot=<file>     score and capture to <file>
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _529_QaCore,
  _529_QaForm,
  NLPDemo.Kit;

var
  AppForm: TQaForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 529 QaDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TQaForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _529_QaCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _529_QaCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
