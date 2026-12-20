program _542_NLP_HotlineLoop;

{
  NLP demo 541 - after-sales ticket NLP closed loop desk.  Lazarus/FPC port of the
  Delphi VCL project S:\NLP_Demo\_542_NLP_HotlineLoop.

  72 labelled tickets (six intents, twelve each, seven train / two dev / three
  test per intent).  One screen shows every stage of the pipeline: keyword
  baseline, first naive Bayes model over character bigrams, fixed test metrics,
  the low confidence review queue, a simulated human review of the validation
  split, the retrain, and the delta the retrain bought.  Nothing is cached from
  the Delphi run: every percentage is measured in process.

  The ticket ledger lives next to the exe as
  _542_NLP_HotlineLoop_data_tickets.csv; when that file is missing the built-in
  set is used instead, so the pair can still be copied anywhere and run.

  Command line:
    --selftest        load, run the whole loop, check, capture, exit
    --clicks          press every button, analyse one sentence, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     load and capture to <file>
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _542_HotlineCore,
  _542_HotlineForm,
  NLPDemo.Kit;

var
  AppForm: THotlineForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 542 HotlineLoop';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(THotlineForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
