{
  _584_NLP_DictDesk - the dictionary desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_584_NLP_DictDesk (_584_DeskForm.pas + _584_DeskForm.dfm +
  _584_DictDeskModel.pas + _584_DictDeskEngine.pas).

  One text, one editable word list, three readings: the dictionary marks terms with the
  tag the user wrote, the atom layer marks fifteen meta kinds, and arbitration keeps the
  longer / more specific candidate and records why the others lost.

  The engine is re implemented on explicit UTF-8 code points (see _584_DictEngine.pas for
  the measurements that made that necessary); the window keeps the source layout.

  All paths are relative to the executable: inputs are read from, and outputs written to,
  the folder the .exe lives in, with the .exe name as prefix.
}
{$I ..\..\dep\Z.Define.inc}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _584_DictEngine,
  _584_DictDesk,
  NLPDemo.Kit;

var
  AppForm: TDictDeskForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 584 词典标注台';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TDictDeskForm, AppForm);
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
