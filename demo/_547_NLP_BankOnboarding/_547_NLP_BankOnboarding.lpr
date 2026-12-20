{
  NLP demo 547 - corporate account onboarding review with a closed NLP loop.
  Lazarus/FPC port of the Delphi VCL project _547_NLP_BankOnboarding
  (_547_LoopUnit.pas + _547_LoopForm.dfm).

  72 labelled onboarding files (six conclusions, twelve each, seven train / two
  dev / three test per conclusion).  One screen shows every stage of the
  pipeline: keyword baseline, first naive Bayes model over character bigrams,
  fixed test metrics, the low confidence review queue, a simulated human review
  of the validation split, the retrain, and the delta the retrain bought.
  Nothing is cached from the Delphi run: every percentage is measured in
  process.  The source screen shows four KPI cards, not five, and this port
  keeps that count.

  The file ledger lives next to the exe as
  _547_NLP_BankOnboarding_data_tickets.csv; when that file is missing the
  built-in set is used instead, so the pair can still be copied anywhere and
  run.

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
  _547_BankCore,
  _547_BankForm,
  NLPDemo.Kit;

var
  AppForm: TBankForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 546 EquipmentTriage';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TBankForm, AppForm);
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
