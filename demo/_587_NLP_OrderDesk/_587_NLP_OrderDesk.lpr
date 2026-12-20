{
  _587_NLP_OrderDesk - the order audit desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_587_NLP_OrderDesk (_587_DeskForm.pas + .dfm, model, engine).

  One order, read twice: the head as label/value lines, the body as a table.  Every item
  row is judged as quantity * price and the head total against the sum of the rows, so a
  single edited number cannot hide behind the ones that still add up.

  The table scanner is re implemented in _587_OrderEngine.pas because Z.NLP.Parse.Table
  does not work under FPC 3.2.2 (see the porting KB, defect 58).

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _587_OrderEngine,
  _587_OrderDesk,
  NLPDemo.Kit;

var
  AppForm: TOrderDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 587 订单金额核对台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TOrderDeskForm, AppForm);
    // --selftest / --clicks / --resize=WxH / --shot=file write their artefacts and close
    AppForm.Run_Mode;
    Application.Run;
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
