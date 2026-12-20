program _531_NLP_ContractDesk;

{
  NLP demo 531 - contract clause audit desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_531_NLP_ContractDesk.

  Eight contracts, one checklist.  Each contract is split into clause sentences,
  tested against eight mandatory clause classes (party, object, price, payment,
  performance, acceptance, penalty, dispute) and scored by a hand-checked risk
  table: unilateral termination +20, unlimited liability +20, automatic renewal
  +12, terms of 60 days or more +15, full prepayment +15, penalty under 5% +10,
  one-sided jurisdiction +8.  score = min(100, missing * 6 + risk points), with
  bands at 60 / 30.  The desk shows the evidence sentence for every hit, because
  a number a lawyer cannot re-check is worth nothing.

  Command line:
    --selftest        audit everything, check, capture, exit
    --clicks          press every button, extend the checklist, capture
    --resize          shrink to 980x620, capture (proves no column collapses)
    --shot=<file>     audit and capture to <file>
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _531_ContractCore,
  _531_ContractForm,
  NLPDemo.Kit;

var
  AppForm: TContractForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 531 ContractDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TContractForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message +
          ' [stage=' + _531_ContractCore.GStage + ']');
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak +
          'stage=' + _531_ContractCore.GStage + sLineBreak);
        Application.Terminate;
      end;
  end;
  EvidenceFinish;
end.
