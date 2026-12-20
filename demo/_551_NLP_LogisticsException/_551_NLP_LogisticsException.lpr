{
  NLP demo 551 - logistics exception dispatch / compensation pre-review with a
  closed NLP loop.  Lazarus/FPC port of the Delphi VCL project
  _551_NLP_LogisticsException (_551_LoopUnit.pas + _551_LoopForm.dfm).

  72 labelled tickets (six exception types, twelve each, seven train / two dev /
  three test per type).  One screen shows every stage of the pipeline: keyword
  baseline, first naive Bayes model over character bigrams, fixed test metrics,
  the low confidence review queue, a simulated human review of the validation
  split, the retrain, and the delta the retrain bought.  Nothing is cached from
  the Delphi run: every percentage is measured in process.  The source screen
  shows four KPI cards, not five, and this port keeps that count.

  All paths are relative to the executable: inputs are read from, and outputs
  written to, the folder the .exe lives in, with the .exe name as prefix.
}
{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _551_LogiCore,
  _551_LogiForm,
  NLPDemo.Kit;

var
  AppForm: TLogiForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 546 EquipmentTriage';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TLogiForm, AppForm);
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
