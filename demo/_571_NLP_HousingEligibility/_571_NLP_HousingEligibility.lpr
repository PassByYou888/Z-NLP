{
  _571_NLP_HousingEligibility - dangerous goods transport document review with a
  closed NLP loop.  Lazarus/FPC port of the Delphi VCL project
  _571_NLP_HousingEligibility (_570_LoopUnit.pas + _570_LoopForm.dfm).

  72 labelled shipments (six defect classes, twelve each, seven train / two dev /
  three test per class).  One screen shows every stage of the pipeline: keyword
  baseline, first naive Bayes model over character bigrams, fixed test metrics, the
  low confidence review queue, a simulated human review of the validation split, the
  retrain, and the delta the retrain bought.  Nothing is cached from the Delphi run:
  every percentage is measured in process.  The source screen shows four KPI cards,
  not five, and this port keeps that count.

  All paths are relative to the executable: inputs are read from, and outputs written
  to, the folder the .exe lives in, with the .exe name as prefix.
}{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _571_HousingCore,
  _571_HousingForm,
  NLPDemo.Kit;

var
  AppForm: THousingForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 570 DangerousGoods';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(THousingForm, AppForm);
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
