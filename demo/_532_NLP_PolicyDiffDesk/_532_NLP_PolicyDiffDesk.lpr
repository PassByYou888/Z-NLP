program _532_NLP_PolicyDiffDesk;

{
  NLP demo 532 - policy revision diff desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_532_NLP_PolicyDiffDesk.

  One policy, two versions.  Articles are aligned in three passes (same number and
  title, then same title, then same number); what is left over is a deletion or an
  addition.  Each pair is judged by named rules rather than by a similarity score
  alone: obligation words (may -> must), number+unit changes (deadline, money,
  ratio, effective date), added population or case, penalty escalation, and
  procedure tightening.  Points are 12 / 5 / 2 for high / medium / low, capped at
  100, and every row keeps the old sentence, the new sentence and the evidence.

  The desk answers the question a compliance reader actually asks: what changed,
  how bad is it, and where is the sentence.

  Command line:
    --selftest        compare everything, check, capture, exit
    --clicks          press every button, filter, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     compare and capture to <file>
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _532_PolicyCore,
  _532_PolicyForm,
  NLPDemo.Kit;

var
  AppForm: TPolicyForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 532 PolicyDiffDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TPolicyForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _532_PolicyCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _532_PolicyCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
