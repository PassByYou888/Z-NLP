{
  _573_NLP_MedicalFund - medical insurance DRG settlement audit with a closed NLP
  loop.  Lazarus/FPC port of the Delphi VCL project _573_NLP_MedicalFund
  (_573_LoopUnit.pas + _573_LoopForm.dfm).

  72 labelled settlement cases (six audit verdicts, twelve each, seven train / two dev /
  three test per class).  One screen shows every stage of the pipeline: keyword
  baseline, first naive Bayes model over character bigrams, fixed test metrics, the
  low confidence review queue, a simulated human review of the validation split, the
  retrain, and the delta the retrain bought.  Nothing is cached from the Delphi run:
  every percentage is measured in process.  The source screen shows four KPI cards,
  not five, and this port keeps that count.

  All paths are relative to the executable: inputs are read from, and outputs written
  to, the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _573_MedicalCore,
  _573_MedicalForm,
  NLPDemo.Kit;

var
  AppForm: TMedicalForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 572 SocialOrgAnnual';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TMedicalForm, AppForm);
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
