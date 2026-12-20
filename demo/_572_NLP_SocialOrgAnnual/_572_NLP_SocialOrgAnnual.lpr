{
  _572_NLP_SocialOrgAnnual - social organisation annual review with a closed NLP
  loop.  Lazarus/FPC port of the Delphi VCL project _572_NLP_SocialOrgAnnual
  (_572_LoopUnit.pas + _572_LoopForm.dfm).

  72 labelled organisations (six problem classes, twelve each, seven train / two dev /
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
  _572_SocialCore,
  _572_SocialForm,
  NLPDemo.Kit;

var
  AppForm: TSocialForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 572 SocialOrgAnnual';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TSocialForm, AppForm);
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
