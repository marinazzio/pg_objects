# frozen_string_literal: true

require_relative 'shared/context'
require_relative 'shared/examples'

RSpec.describe PgObjects::ParsedObject::BaseType do
  include DbObjectHelpers

  include_context 'with parsed object context'
  it_behaves_like 'parsed object'
  it_behaves_like 'rejects malformed statement'
  it_behaves_like 'rejects malformed statement when collecting references'

  context 'with I/O functions and type options' do
    let(:stmt) do
      parse_statement(<<~SQL)
        CREATE TYPE app.b (
          INPUT = app.b_in, OUTPUT = b_out, RECEIVE = b_recv, SEND = b_send,
          TYPMOD_IN = b_tmin, TYPMOD_OUT = b_tmout, ANALYZE = b_analyze, SUBSCRIPT = b_sub,
          ELEMENT = app.elem, LIKE = other_t, ALIGNMENT = int4, STORAGE = plain, INTERNALLENGTH = 16
        )
      SQL
    end

    it 'references the support functions and the element and LIKE types' do
      expect(subject.references).to contain_exactly(
        build_reference(:function, 'app.b_in'), build_reference(:function, 'b_out'),
        build_reference(:function, 'b_recv'), build_reference(:function, 'b_send'),
        build_reference(:function, 'b_tmin'), build_reference(:function, 'b_tmout'),
        build_reference(:function, 'b_analyze'), build_reference(:function, 'b_sub'),
        build_reference(:type, 'app.elem'), build_reference(:type, 'other_t')
      )
    end
  end

  context 'with a shell type' do
    let(:stmt) { parse_statement('CREATE TYPE b') }

    it 'references nothing' do
      expect(subject.references).to eq([])
    end

    it 'is a shell type' do
      expect(subject).to be_shell_type
    end
  end

  it 'raises MalformedStatementError when checking a malformed statement for a shell type' do
    expect { described_class.new(parse_statement('SELECT 1')).shell_type? }
      .to raise_error(PgObjects::MalformedStatementError, /#{described_class}/)
  end

  it 'is not a shell type when it has a definition' do
    expect(subject).not_to be_shell_type
  end

  it 'references the input and output functions' do
    expect(subject.references).to contain_exactly(
      build_reference(:function, 'type_in_func'), build_reference(:function, 'type_out_func')
    )
  end
end
